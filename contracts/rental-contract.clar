;; Rental Contract Smart Contract
;; Automates rent payments and handles maintenance request workflows

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_PAYMENT_NOT_FOUND (err u201))
(define-constant ERR_INSUFFICIENT_PAYMENT (err u202))
(define-constant ERR_PAYMENT_ALREADY_EXISTS (err u203))
(define-constant ERR_LEASE_NOT_FOUND (err u204))
(define-constant ERR_LEASE_EXPIRED (err u205))
(define-constant ERR_INVALID_PARAMETERS (err u206))
(define-constant ERR_MAINTENANCE_NOT_FOUND (err u207))
(define-constant ERR_DEPOSIT_INSUFFICIENT (err u208))
(define-constant ERR_PAYMENT_OVERDUE (err u209))
(define-constant ERR_LEASE_NOT_ACTIVE (err u210))

;; Payment constants
(define-constant LATE_PAYMENT_PENALTY_RATE u5) ;; 5% late fee
(define-constant GRACE_PERIOD_DAYS u7) ;; 7 days grace period
(define-constant BLOCKS_PER_DAY u144) ;; Approximate blocks per day

;; Data Variables
(define-data-var next-payment-id uint u1)
(define-data-var next-lease-id uint u1)
(define-data-var next-maintenance-id uint u1)
(define-data-var total-revenue uint u0)
(define-data-var total-deposits-held uint u0)
(define-data-var total-maintenance-requests uint u0)

;; Data Maps
;; Lease agreements
(define-map leases
  { lease-id: uint }
  {
    room-id: uint,
    student: principal,
    monthly-rent: uint,
    security-deposit: uint,
    lease-start: uint,
    lease-end: uint,
    deposit-paid: bool,
    status: (string-ascii 20),
    created-at: uint,
    manager: principal
  }
)

;; Payment records
(define-map payments
  { payment-id: uint }
  {
    lease-id: uint,
    student: principal,
    amount: uint,
    payment-type: (string-ascii 20), ;; "rent", "deposit", "penalty"
    due-date: uint,
    paid-date: uint,
    status: (string-ascii 20), ;; "pending", "paid", "overdue"
    penalty-amount: uint,
    payment-method: (string-ascii 50)
  }
)

;; Maintenance requests
(define-map maintenance-requests
  { maintenance-id: uint }
  {
    room-id: uint,
    student: principal,
    description: (string-ascii 500),
    category: (string-ascii 50), ;; "plumbing", "electrical", "cleaning", etc.
    priority: (string-ascii 20), ;; "low", "medium", "high", "urgent"
    status: (string-ascii 20), ;; "submitted", "assigned", "in-progress", "completed"
    estimated-cost: uint,
    actual-cost: uint,
    assigned-to: (optional principal),
    submitted-at: uint,
    completed-at: (optional uint),
    notes: (string-ascii 300)
  }
)

;; Student payment history for quick lookup
(define-map student-payments
  { student: principal, lease-id: uint }
  { 
    total-paid: uint, 
    payments-made: uint, 
    overdue-payments: uint,
    last-payment-date: uint
  }
)

;; Lease payment schedule
(define-map payment-schedule
  { lease-id: uint, period: uint } ;; period = month number (1, 2, 3...)
  {
    due-date: uint,
    amount: uint,
    payment-id: (optional uint),
    paid: bool
  }
)

;; Security deposits tracking
(define-map deposits
  { lease-id: uint }
  {
    amount: uint,
    held-at: uint,
    released: bool,
    release-date: (optional uint),
    deductions: uint,
    release-amount: uint,
    release-reason: (string-ascii 200)
  }
)

;; Maintenance costs by room for tracking
(define-map room-maintenance-costs
  { room-id: uint }
  {
    total-requests: uint,
    total-cost: uint,
    last-maintenance: uint,
    recurring-issues: uint
  }
)

;; Public Functions

;; Create a new lease agreement
(define-public (create-lease
  (room-id uint)
  (student principal)
  (monthly-rent uint)
  (security-deposit uint)
  (lease-start uint)
  (lease-end uint)
  (manager principal)
)
  (let
    (
      (lease-id (var-get next-lease-id))
      (current-block-height burn-block-height)
    )
    ;; Only contract owner or manager can create leases
    (asserts! 
      (or 
        (is-eq tx-sender CONTRACT_OWNER)
        (is-eq tx-sender manager)
      ) 
      ERR_UNAUTHORIZED
    )
    
    ;; Validate parameters
    (asserts! (> monthly-rent u0) ERR_INVALID_PARAMETERS)
    (asserts! (> security-deposit u0) ERR_INVALID_PARAMETERS)
    (asserts! (> lease-end lease-start) ERR_INVALID_PARAMETERS)
    
    ;; Create lease record
    (map-set leases
      { lease-id: lease-id }
      {
        room-id: room-id,
        student: student,
        monthly-rent: monthly-rent,
        security-deposit: security-deposit,
        lease-start: lease-start,
        lease-end: lease-end,
        deposit-paid: false,
        status: "active",
        created-at: current-block-height,
        manager: manager
      }
    )
    
    ;; Initialize student payment history
    (map-set student-payments
      { student: student, lease-id: lease-id }
      {
        total-paid: u0,
        payments-made: u0,
        overdue-payments: u0,
        last-payment-date: u0
      }
    )
    
    ;; Initialize deposit tracking
    (map-set deposits
      { lease-id: lease-id }
      {
        amount: security-deposit,
        held-at: u0,
        released: false,
        release-date: none,
        deductions: u0,
        release-amount: u0,
        release-reason: ""
      }
    )
    
    ;; Update counter
    (var-set next-lease-id (+ lease-id u1))
    
    (ok lease-id)
  )
)

;; Process rent payment
(define-public (process-payment
  (lease-id uint)
  (amount uint)
  (payment-type (string-ascii 20))
  (payment-method (string-ascii 50))
)
  (let
    (
      (payment-id (var-get next-payment-id))
      (current-block-height burn-block-height)
      (lease-data (unwrap! (map-get? leases { lease-id: lease-id }) ERR_LEASE_NOT_FOUND))
      (student-payment-history (unwrap! 
        (map-get? student-payments { student: (get student lease-data), lease-id: lease-id })
        ERR_PAYMENT_NOT_FOUND
      ))
    )
    ;; Only student or manager can process payments
    (asserts! 
      (or 
        (is-eq tx-sender (get student lease-data))
        (is-eq tx-sender (get manager lease-data))
        (is-eq tx-sender CONTRACT_OWNER)
      ) 
      ERR_UNAUTHORIZED
    )
    
    ;; Validate lease is active
    (asserts! (is-eq (get status lease-data) "active") ERR_LEASE_NOT_ACTIVE)
    
    ;; Validate payment amount
    (asserts! (> amount u0) ERR_INVALID_PARAMETERS)
    
    ;; Calculate due date (assuming monthly payments)
    (let
      (
        (due-date (+ (get lease-start lease-data) 
                    (* (+ (get payments-made student-payment-history) u1) 
                       (* u30 BLOCKS_PER_DAY))))
      )
      
      ;; Create payment record
      (map-set payments
        { payment-id: payment-id }
        {
          lease-id: lease-id,
          student: (get student lease-data),
          amount: amount,
          payment-type: payment-type,
          due-date: due-date,
          paid-date: current-block-height,
          status: "paid",
          penalty-amount: u0,
          payment-method: payment-method
        }
      )
      
      ;; Update student payment history
      (map-set student-payments
        { student: (get student lease-data), lease-id: lease-id }
        (merge student-payment-history 
          {
            total-paid: (+ (get total-paid student-payment-history) amount),
            payments-made: (+ (get payments-made student-payment-history) u1),
            last-payment-date: current-block-height
          }
        )
      )
      
      ;; Update total revenue if it's a rent payment
      (if (is-eq payment-type "rent")
        (var-set total-revenue (+ (var-get total-revenue) amount))
        true
      )
      
      ;; Handle deposit payment
      (if (is-eq payment-type "deposit")
        (begin
          (map-set leases
            { lease-id: lease-id }
            (merge lease-data { deposit-paid: true })
          )
          (map-set deposits
            { lease-id: lease-id }
            (merge (unwrap-panic (map-get? deposits { lease-id: lease-id }))
              { held-at: current-block-height }
            )
          )
          (var-set total-deposits-held (+ (var-get total-deposits-held) amount))
        )
        true
      )
      
      ;; Update counter
      (var-set next-payment-id (+ payment-id u1))
      
      (ok payment-id)
    )
  )
)

;; Submit maintenance request
(define-public (submit-maintenance-request
  (room-id uint)
  (description (string-ascii 500))
  (category (string-ascii 50))
  (priority (string-ascii 20))
  (estimated-cost uint)
)
  (let
    (
      (maintenance-id (var-get next-maintenance-id))
      (current-block-height burn-block-height)
    )
    ;; Any authenticated user can submit maintenance requests
    (asserts! (> (len description) u0) ERR_INVALID_PARAMETERS)
    
    ;; Create maintenance request
    (map-set maintenance-requests
      { maintenance-id: maintenance-id }
      {
        room-id: room-id,
        student: tx-sender,
        description: description,
        category: category,
        priority: priority,
        status: "submitted",
        estimated-cost: estimated-cost,
        actual-cost: u0,
        assigned-to: none,
        submitted-at: current-block-height,
        completed-at: none,
        notes: ""
      }
    )
    
    ;; Update room maintenance tracking
    (let
      (
        (room-maintenance (default-to 
          { total-requests: u0, total-cost: u0, last-maintenance: u0, recurring-issues: u0 }
          (map-get? room-maintenance-costs { room-id: room-id })
        ))
      )
      (map-set room-maintenance-costs
        { room-id: room-id }
        (merge room-maintenance 
          {
            total-requests: (+ (get total-requests room-maintenance) u1),
            last-maintenance: current-block-height
          }
        )
      )
    )
    
    ;; Update global counter
    (var-set total-maintenance-requests (+ (var-get total-maintenance-requests) u1))
    (var-set next-maintenance-id (+ maintenance-id u1))
    
    (ok maintenance-id)
  )
)

;; Release security deposit
(define-public (release-deposit
  (lease-id uint)
  (deduction-amount uint)
  (release-reason (string-ascii 200))
)
  (let
    (
      (lease-data (unwrap! (map-get? leases { lease-id: lease-id }) ERR_LEASE_NOT_FOUND))
      (deposit-data (unwrap! (map-get? deposits { lease-id: lease-id }) ERR_DEPOSIT_INSUFFICIENT))
      (current-block-height burn-block-height)
    )
    ;; Only manager or contract owner can release deposits
    (asserts! 
      (or 
        (is-eq tx-sender (get manager lease-data))
        (is-eq tx-sender CONTRACT_OWNER)
      ) 
      ERR_UNAUTHORIZED
    )
    
    ;; Check if lease has ended or been terminated
    (asserts! 
      (or 
        (> current-block-height (get lease-end lease-data))
        (is-eq (get status lease-data) "terminated")
      )
      ERR_LEASE_NOT_ACTIVE
    )
    
    ;; Validate deduction doesn't exceed deposit
    (asserts! (<= deduction-amount (get amount deposit-data)) ERR_DEPOSIT_INSUFFICIENT)
    
    ;; Calculate release amount
    (let
      (
        (release-amount (- (get amount deposit-data) deduction-amount))
      )
      
      ;; Update deposit record
      (map-set deposits
        { lease-id: lease-id }
        (merge deposit-data
          {
            released: true,
            release-date: (some current-block-height),
            deductions: deduction-amount,
            release-amount: release-amount,
            release-reason: release-reason
          }
        )
      )
      
      ;; Update global deposit tracking
      (var-set total-deposits-held (- (var-get total-deposits-held) (get amount deposit-data)))
      
      (ok release-amount)
    )
  )
)

;; Calculate late payment penalty
(define-public (calculate-penalty
  (payment-id uint)
)
  (let
    (
      (payment-data (unwrap! (map-get? payments { payment-id: payment-id }) ERR_PAYMENT_NOT_FOUND))
      (current-block-height burn-block-height)
      (grace-period-blocks (* GRACE_PERIOD_DAYS BLOCKS_PER_DAY))
    )
    ;; Check if payment is overdue
    (let
      (
        (days-overdue (if (and 
                            (> current-block-height (+ (get due-date payment-data) grace-period-blocks))
                            (is-eq (get status payment-data) "pending"))
                        (/ (- current-block-height (get due-date payment-data) grace-period-blocks) BLOCKS_PER_DAY)
                        u0))
        (penalty-amount (if (> days-overdue u0)
                          (/ (* (get amount payment-data) LATE_PAYMENT_PENALTY_RATE) u100)
                          u0))
      )
      
      ;; Update payment with penalty if overdue
      (if (> penalty-amount u0)
        (map-set payments
          { payment-id: payment-id }
          (merge payment-data 
            {
              penalty-amount: penalty-amount,
              status: "overdue"
            }
          )
        )
        true
      )
      
      (ok penalty-amount)
    )
  )
)

;; Read-Only Functions

;; Get lease information
(define-read-only (get-lease (lease-id uint))
  (map-get? leases { lease-id: lease-id })
)

;; Get payment information
(define-read-only (get-payment (payment-id uint))
  (map-get? payments { payment-id: payment-id })
)

;; Get maintenance request information
(define-read-only (get-maintenance-request (maintenance-id uint))
  (map-get? maintenance-requests { maintenance-id: maintenance-id })
)

;; Get student payment history
(define-read-only (get-student-payment-history (student principal) (lease-id uint))
  (map-get? student-payments { student: student, lease-id: lease-id })
)

;; Get deposit information
(define-read-only (get-deposit-info (lease-id uint))
  (map-get? deposits { lease-id: lease-id })
)

;; Get room maintenance costs
(define-read-only (get-room-maintenance-costs (room-id uint))
  (map-get? room-maintenance-costs { room-id: room-id })
)

;; Get system financial statistics
(define-read-only (get-financial-stats)
  {
    total-revenue: (var-get total-revenue),
    total-deposits-held: (var-get total-deposits-held),
    total-maintenance-requests: (var-get total-maintenance-requests),
    next-payment-id: (var-get next-payment-id),
    next-lease-id: (var-get next-lease-id)
  }
)

;; Check if payment is overdue
(define-read-only (check-payment-status (payment-id uint))
  (match (map-get? payments { payment-id: payment-id })
    payment-data
    (let
      (
        (current-block-height burn-block-height)
        (grace-period-blocks (* GRACE_PERIOD_DAYS BLOCKS_PER_DAY))
        (overdue-threshold (+ (get due-date payment-data) grace-period-blocks))
      )
      {
        payment-exists: true,
        is-paid: (is-eq (get status payment-data) "paid"),
        is-overdue: (and 
          (> current-block-height overdue-threshold)
          (not (is-eq (get status payment-data) "paid"))
        ),
        days-overdue: (if (> current-block-height overdue-threshold)
                        (/ (- current-block-height overdue-threshold) BLOCKS_PER_DAY)
                        u0),
        penalty-amount: (get penalty-amount payment-data)
      }
    )
    { payment-exists: false, is-paid: false, is-overdue: false, days-overdue: u0, penalty-amount: u0 }
  )
)

;; Validate lease eligibility
(define-read-only (validate-lease-eligibility (student principal))
  {
    eligible: true, ;; In real implementation, add more validation logic
    current-leases: u0, ;; Would count active leases for student
    credit-score: u700 ;; Placeholder for credit scoring system
  }
)
