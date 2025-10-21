;; Housing Registry Smart Contract
;; Manages dormitory registration, room inventory, and occupancy tracking

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_DORMITORY_EXISTS (err u101))
(define-constant ERR_DORMITORY_NOT_FOUND (err u102))
(define-constant ERR_ROOM_EXISTS (err u103))
(define-constant ERR_ROOM_NOT_FOUND (err u104))
(define-constant ERR_ROOM_OCCUPIED (err u105))
(define-constant ERR_INVALID_CAPACITY (err u106))
(define-constant ERR_STUDENT_ALREADY_ALLOCATED (err u107))
(define-constant ERR_INVALID_PARAMETERS (err u108))
(define-constant ERR_ROOM_NOT_AVAILABLE (err u109))

;; Data Variables
(define-data-var next-dormitory-id uint u1)
(define-data-var next-room-id uint u1)
(define-data-var next-allocation-id uint u1)
(define-data-var total-dormitories uint u0)
(define-data-var total-rooms uint u0)
(define-data-var occupied-rooms uint u0)

;; Data Maps
;; Dormitory information
(define-map dormitories
  { dormitory-id: uint }
  {
    name: (string-ascii 100),
    location: (string-ascii 200),
    manager: principal,
    total-rooms: uint,
    occupied-rooms: uint,
    amenities: (string-ascii 500),
    created-at: uint,
    active: bool
  }
)

;; Room information
(define-map rooms
  { room-id: uint }
  {
    dormitory-id: uint,
    room-number: (string-ascii 20),
    capacity: uint,
    occupied: uint,
    room-type: (string-ascii 50),
    monthly-rent: uint,
    deposit-amount: uint,
    amenities: (string-ascii 300),
    available: bool,
    created-at: uint
  }
)

;; Room allocations
(define-map allocations
  { allocation-id: uint }
  {
    room-id: uint,
    student: principal,
    allocated-at: uint,
    lease-start: uint,
    lease-end: uint,
    deposit-paid: uint,
    status: (string-ascii 20),
    preferences: (string-ascii 200)
  }
)

;; Student to allocation mapping (one student can have only one active allocation)
(define-map student-allocations
  { student: principal }
  { allocation-id: uint, room-id: uint, active: bool }
)

;; Room availability index for quick searches
(define-map room-availability
  { room-type: (string-ascii 50), dormitory-id: uint }
  { available-rooms: (list 100 uint) }
)

;; Dormitory statistics
(define-map dormitory-stats
  { dormitory-id: uint }
  {
    occupancy-rate: uint,
    revenue-generated: uint,
    maintenance-requests: uint,
    last-updated: uint
  }
)

;; Public Functions

;; Register a new dormitory
(define-public (register-dormitory
  (name (string-ascii 100))
  (location (string-ascii 200))
  (manager principal)
  (amenities (string-ascii 500))
)
  (let
    (
      (dormitory-id (var-get next-dormitory-id))
      (current-block-height burn-block-height)
    )
    ;; Only contract owner can register dormitories
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    ;; Validate input parameters
    (asserts! (> (len name) u0) ERR_INVALID_PARAMETERS)
    (asserts! (> (len location) u0) ERR_INVALID_PARAMETERS)
    
    ;; Store dormitory information
    (map-set dormitories
      { dormitory-id: dormitory-id }
      {
        name: name,
        location: location,
        manager: manager,
        total-rooms: u0,
        occupied-rooms: u0,
        amenities: amenities,
        created-at: current-block-height,
        active: true
      }
    )
    
    ;; Initialize dormitory statistics
    (map-set dormitory-stats
      { dormitory-id: dormitory-id }
      {
        occupancy-rate: u0,
        revenue-generated: u0,
        maintenance-requests: u0,
        last-updated: current-block-height
      }
    )
    
    ;; Update counters
    (var-set next-dormitory-id (+ dormitory-id u1))
    (var-set total-dormitories (+ (var-get total-dormitories) u1))
    
    (ok dormitory-id)
  )
)

;; Register a new room in a dormitory
(define-public (register-room
  (dormitory-id uint)
  (room-number (string-ascii 20))
  (capacity uint)
  (room-type (string-ascii 50))
  (monthly-rent uint)
  (deposit-amount uint)
  (amenities (string-ascii 300))
)
  (let
    (
      (room-id (var-get next-room-id))
      (current-block-height burn-block-height)
      (dormitory-data (unwrap! (map-get? dormitories { dormitory-id: dormitory-id }) ERR_DORMITORY_NOT_FOUND))
    )
    ;; Only dormitory manager or contract owner can register rooms
    (asserts! 
      (or 
        (is-eq tx-sender CONTRACT_OWNER)
        (is-eq tx-sender (get manager dormitory-data))
      ) 
      ERR_UNAUTHORIZED
    )
    
    ;; Validate parameters
    (asserts! (> capacity u0) ERR_INVALID_CAPACITY)
    (asserts! (> (len room-number) u0) ERR_INVALID_PARAMETERS)
    (asserts! (> monthly-rent u0) ERR_INVALID_PARAMETERS)
    
    ;; Store room information
    (map-set rooms
      { room-id: room-id }
      {
        dormitory-id: dormitory-id,
        room-number: room-number,
        capacity: capacity,
        occupied: u0,
        room-type: room-type,
        monthly-rent: monthly-rent,
        deposit-amount: deposit-amount,
        amenities: amenities,
        available: true,
        created-at: current-block-height
      }
    )
    
    ;; Update dormitory room count
    (map-set dormitories
      { dormitory-id: dormitory-id }
      (merge dormitory-data { total-rooms: (+ (get total-rooms dormitory-data) u1) })
    )
    
    ;; Update counters
    (var-set next-room-id (+ room-id u1))
    (var-set total-rooms (+ (var-get total-rooms) u1))
    
    (ok room-id)
  )
)

;; Allocate a room to a student
(define-public (allocate-room
  (room-id uint)
  (student principal)
  (lease-start uint)
  (lease-end uint)
  (deposit-paid uint)
  (preferences (string-ascii 200))
)
  (let
    (
      (allocation-id (var-get next-allocation-id))
      (current-block-height burn-block-height)
      (room-data (unwrap! (map-get? rooms { room-id: room-id }) ERR_ROOM_NOT_FOUND))
      (dormitory-data (unwrap! (map-get? dormitories { dormitory-id: (get dormitory-id room-data) }) ERR_DORMITORY_NOT_FOUND))
      (existing-allocation (map-get? student-allocations { student: student }))
    )
    ;; Only dormitory manager or contract owner can allocate rooms
    (asserts! 
      (or 
        (is-eq tx-sender CONTRACT_OWNER)
        (is-eq tx-sender (get manager dormitory-data))
      ) 
      ERR_UNAUTHORIZED
    )
    
    ;; Check if room is available
    (asserts! (get available room-data) ERR_ROOM_NOT_AVAILABLE)
    (asserts! (< (get occupied room-data) (get capacity room-data)) ERR_ROOM_OCCUPIED)
    
    ;; Check if student doesn't have an active allocation
    (asserts! 
      (match existing-allocation
        some-allocation (not (get active some-allocation))
        true
      )
      ERR_STUDENT_ALREADY_ALLOCATED
    )
    
    ;; Validate lease dates
    (asserts! (> lease-end lease-start) ERR_INVALID_PARAMETERS)
    
    ;; Create allocation record
    (map-set allocations
      { allocation-id: allocation-id }
      {
        room-id: room-id,
        student: student,
        allocated-at: current-block-height,
        lease-start: lease-start,
        lease-end: lease-end,
        deposit-paid: deposit-paid,
        status: "active",
        preferences: preferences
      }
    )
    
    ;; Update student allocation mapping
    (map-set student-allocations
      { student: student }
      { allocation-id: allocation-id, room-id: room-id, active: true }
    )
    
    ;; Update room occupancy
    (map-set rooms
      { room-id: room-id }
      (merge room-data { occupied: (+ (get occupied room-data) u1) })
    )
    
    ;; Update dormitory occupancy
    (map-set dormitories
      { dormitory-id: (get dormitory-id room-data) }
      (merge dormitory-data { occupied-rooms: (+ (get occupied-rooms dormitory-data) u1) })
    )
    
    ;; Update global counter
    (var-set occupied-rooms (+ (var-get occupied-rooms) u1))
    (var-set next-allocation-id (+ allocation-id u1))
    
    (ok allocation-id)
  )
)

;; Update room occupancy status
(define-public (update-room-occupancy
  (room-id uint)
  (new-occupied uint)
)
  (let
    (
      (room-data (unwrap! (map-get? rooms { room-id: room-id }) ERR_ROOM_NOT_FOUND))
      (dormitory-data (unwrap! (map-get? dormitories { dormitory-id: (get dormitory-id room-data) }) ERR_DORMITORY_NOT_FOUND))
    )
    ;; Only dormitory manager or contract owner can update occupancy
    (asserts! 
      (or 
        (is-eq tx-sender CONTRACT_OWNER)
        (is-eq tx-sender (get manager dormitory-data))
      ) 
      ERR_UNAUTHORIZED
    )
    
    ;; Validate new occupancy doesn't exceed capacity
    (asserts! (<= new-occupied (get capacity room-data)) ERR_INVALID_CAPACITY)
    
    ;; Update room occupancy
    (map-set rooms
      { room-id: room-id }
      (merge room-data { occupied: new-occupied })
    )
    
    (ok true)
  )
)

;; Read-Only Functions

;; Get dormitory information
(define-read-only (get-dormitory (dormitory-id uint))
  (map-get? dormitories { dormitory-id: dormitory-id })
)

;; Get room information
(define-read-only (get-room (room-id uint))
  (map-get? rooms { room-id: room-id })
)

;; Get allocation information
(define-read-only (get-allocation (allocation-id uint))
  (map-get? allocations { allocation-id: allocation-id })
)

;; Get student's current allocation
(define-read-only (get-student-allocation (student principal))
  (map-get? student-allocations { student: student })
)

;; Get dormitory statistics
(define-read-only (get-dormitory-stats (dormitory-id uint))
  (map-get? dormitory-stats { dormitory-id: dormitory-id })
)

;; Check room availability
(define-read-only (check-room-availability (room-id uint))
  (match (map-get? rooms { room-id: room-id })
    room-data 
    {
      available: (and 
        (get available room-data)
        (< (get occupied room-data) (get capacity room-data))
      ),
      capacity: (get capacity room-data),
      occupied: (get occupied room-data),
      remaining-spots: (- (get capacity room-data) (get occupied room-data))
    }
    { available: false, capacity: u0, occupied: u0, remaining-spots: u0 }
  )
)

;; Get system-wide statistics
(define-read-only (get-system-stats)
  {
    total-dormitories: (var-get total-dormitories),
    total-rooms: (var-get total-rooms),
    occupied-rooms: (var-get occupied-rooms),
    available-rooms: (- (var-get total-rooms) (var-get occupied-rooms)),
    occupancy-rate: (if (> (var-get total-rooms) u0)
                      (/ (* (var-get occupied-rooms) u100) (var-get total-rooms))
                      u0)
  }
)

;; Validate room allocation eligibility
(define-read-only (validate-allocation-eligibility
  (student principal)
  (room-id uint)
)
  (let
    (
      (room-data (map-get? rooms { room-id: room-id }))
      (existing-allocation (map-get? student-allocations { student: student }))
    )
    {
      room-exists: (is-some room-data),
      room-available: (match room-data
        some-room (and 
          (get available some-room)
          (< (get occupied some-room) (get capacity some-room))
        )
        false
      ),
      student-eligible: (match existing-allocation
        some-allocation (not (get active some-allocation))
        true
      )
    }
  )
)
