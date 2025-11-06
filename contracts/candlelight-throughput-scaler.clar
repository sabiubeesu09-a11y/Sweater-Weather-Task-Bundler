;; title: candlelight-throughput-scaler
;; version: 1.0.0
;; summary: Scales task output proportional to cinnamon scent levels
;; description: This contract manages throughput scaling based on environmental
;;              comfort levels, specifically tracking scent intensity and its
;;              correlation to productivity output during cozy seasons.

;; constants
;;
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-invalid-scent-level (err u101))
(define-constant err-invalid-throughput (err u102))
(define-constant err-user-not-found (err u103))
(define-constant err-invalid-baseline (err u104))
(define-constant err-calculation-overflow (err u105))
(define-constant err-zero-division (err u106))

;; Scent level ranges (0-100 scale)
(define-constant min-scent-level u0)
(define-constant max-scent-level u100)
(define-constant optimal-scent-level u75)

;; Scaling factors (multiplied by 100 for precision)
(define-constant base-multiplier u100)
(define-constant max-multiplier u200)
(define-constant min-multiplier u50)

;; data vars
;;
(define-data-var total-users uint u0)
(define-data-var global-average-scent uint u50)
(define-data-var contract-active bool true)

;; data maps
;;
;; User metrics storage
(define-map user-metrics
  principal
  {
    current-scent-level: uint,
    baseline-throughput: uint,
    total-tasks-completed: uint,
    last-updated: uint,
    historical-average: uint,
    registered-block: uint
  }
)

;; Scent level history for trend analysis
(define-map scent-history
  { user: principal, timestamp: uint }
  { scent-level: uint, throughput: uint }
)

;; Daily statistics
(define-map daily-stats
  { user: principal, day: uint }
  {
    total-throughput: uint,
    average-scent: uint,
    tasks-completed: uint
  }
)

;; public functions
;;

;; Register or update user's scent level
(define-public (register-scent-level (scent-level uint))
  (let
    (
      (caller tx-sender)
      (current-block stacks-block-height)
    )
    ;; Validate scent level
    (asserts! (and (>= scent-level min-scent-level) 
                   (<= scent-level max-scent-level)) 
              err-invalid-scent-level)
    
    ;; Get or create user metrics
    (match (map-get? user-metrics caller)
      existing-metrics
        ;; Update existing user
        (begin
          (map-set user-metrics caller
            (merge existing-metrics {
              current-scent-level: scent-level,
              last-updated: current-block,
              historical-average: (/ (+ (get historical-average existing-metrics) scent-level) u2)
            })
          )
          (ok true)
        )
      ;; Register new user
      (begin
        (map-set user-metrics caller {
          current-scent-level: scent-level,
          baseline-throughput: u100,
          total-tasks-completed: u0,
          last-updated: current-block,
          historical-average: scent-level,
          registered-block: current-block
        })
        (var-set total-users (+ (var-get total-users) u1))
        (ok true)
      )
    )
  )
)

;; Calculate scaled throughput based on scent level
(define-public (calculate-throughput (base-throughput uint) (scent-level uint))
  (let
    (
      (caller tx-sender)
      (scaling-factor (calculate-scaling-factor scent-level))
      (scaled-output (/ (* base-throughput scaling-factor) base-multiplier))
    )
    ;; Validate inputs
    (asserts! (> base-throughput u0) err-invalid-throughput)
    (asserts! (and (>= scent-level min-scent-level) 
                   (<= scent-level max-scent-level)) 
              err-invalid-scent-level)
    
    ;; Update user metrics
    (match (map-get? user-metrics caller)
      existing-metrics
        (begin
          (map-set user-metrics caller
            (merge existing-metrics {
              current-scent-level: scent-level,
              total-tasks-completed: (+ (get total-tasks-completed existing-metrics) u1),
              last-updated: stacks-block-height
            })
          )
          (ok scaled-output)
        )
      err-user-not-found
    )
  )
)

;; Update user's baseline throughput
(define-public (update-baseline (new-baseline uint))
  (let
    (
      (caller tx-sender)
    )
    (asserts! (> new-baseline u0) err-invalid-baseline)
    
    (match (map-get? user-metrics caller)
      existing-metrics
        (begin
          (map-set user-metrics caller
            (merge existing-metrics { baseline-throughput: new-baseline })
          )
          (ok true)
        )
      err-user-not-found
    )
  )
)

;; Record throughput for historical tracking
(define-public (record-throughput (throughput uint))
  (let
    (
      (caller tx-sender)
      (current-time stacks-block-height)
    )
    (match (map-get? user-metrics caller)
      user-data
        (begin
          (map-set scent-history
            { user: caller, timestamp: current-time }
            {
              scent-level: (get current-scent-level user-data),
              throughput: throughput
            }
          )
          (ok true)
        )
      err-user-not-found
    )
  )
)

;; Toggle contract active state (owner only)
(define-public (toggle-contract-state)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-active (not (var-get contract-active)))
    (ok (var-get contract-active))
  )
)

;; read only functions
;;

;; Get user metrics
(define-read-only (get-user-metrics (user principal))
  (ok (map-get? user-metrics user))
)

;; Get current scent level for user
(define-read-only (get-scent-level (user principal))
  (match (map-get? user-metrics user)
    metrics (ok (get current-scent-level metrics))
    err-user-not-found
  )
)

;; Get historical data
(define-read-only (get-scent-history (user principal) (timestamp uint))
  (ok (map-get? scent-history { user: user, timestamp: timestamp }))
)

;; Get total registered users
(define-read-only (get-total-users)
  (ok (var-get total-users))
)

;; Check if contract is active
(define-read-only (is-contract-active)
  (ok (var-get contract-active))
)

;; Get global average scent level
(define-read-only (get-global-average)
  (ok (var-get global-average-scent))
)

;; Calculate expected throughput for given scent level
(define-read-only (preview-throughput (base-throughput uint) (scent-level uint))
  (let
    (
      (scaling-factor (calculate-scaling-factor scent-level))
      (scaled-output (/ (* base-throughput scaling-factor) base-multiplier))
    )
    (ok scaled-output)
  )
)

;; private functions
;;

;; Calculate scaling factor based on scent level
(define-private (calculate-scaling-factor (scent-level uint))
  (if (<= scent-level optimal-scent-level)
    ;; Linear scaling from min to optimal
    (+ min-multiplier 
       (/ (* (- scent-level min-scent-level) (- base-multiplier min-multiplier)) 
          optimal-scent-level))
    ;; Diminishing returns above optimal
    (+ base-multiplier
       (/ (* (- scent-level optimal-scent-level) (- max-multiplier base-multiplier))
          (* u2 (- max-scent-level optimal-scent-level))))
  )
)

