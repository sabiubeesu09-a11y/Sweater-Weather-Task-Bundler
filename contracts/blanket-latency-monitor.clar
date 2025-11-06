;; title: blanket-latency-monitor
;; version: 1.0.0
;; summary: Tracks how warmth slows sprint velocity
;; description: This contract monitors and analyzes the relationship between
;;              environmental warmth/comfort levels and task completion velocity,
;;              providing insights into productivity patterns during cozy seasons.

;; constants
;;
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-invalid-warmth-level (err u201))
(define-constant err-invalid-velocity (err u202))
(define-constant err-user-not-initialized (err u203))
(define-constant err-sprint-not-found (err u204))
(define-constant err-invalid-sprint-duration (err u205))
(define-constant err-calculation-error (err u206))

;; Warmth level ranges (0-100 scale)
(define-constant min-warmth-level u0)
(define-constant max-warmth-level u100)
(define-constant ideal-warmth-level u72)

;; Velocity impact factors (percentage based)
(define-constant base-velocity u100)
(define-constant max-velocity-reduction u50)
(define-constant min-velocity u25)

;; Sprint durations (in blocks)
(define-constant min-sprint-duration u10)
(define-constant max-sprint-duration u1000)

;; data vars
;;
(define-data-var total-sprints uint u0)
(define-data-var active-users uint u0)
(define-data-var global-warmth-average uint u50)
(define-data-var monitoring-enabled bool true)

;; data maps
;;
;; User velocity profiles
(define-map user-profiles
  principal
  {
    current-warmth: uint,
    baseline-velocity: uint,
    total-sprints: uint,
    average-latency: uint,
    last-sprint-block: uint,
    registration-block: uint,
    cumulative-velocity-loss: uint
  }
)

;; Sprint tracking
(define-map sprint-data
  { user: principal, sprint-id: uint }
  {
    start-block: uint,
    end-block: uint,
    warmth-level: uint,
    tasks-completed: uint,
    actual-velocity: uint,
    expected-velocity: uint,
    latency-impact: uint
  }
)

;; Warmth level recordings
(define-map warmth-recordings
  { user: principal, block: uint }
  { warmth: uint, velocity-at-time: uint }
)

;; Latency statistics per user
(define-map latency-stats
  principal
  {
    min-latency: uint,
    max-latency: uint,
    average-latency: uint,
    total-measurements: uint
  }
)

;; public functions
;;

;; Initialize or update user profile with warmth level
(define-public (record-warmth (warmth-level uint))
  (let
    (
      (caller tx-sender)
      (current-block stacks-block-height)
    )
    ;; Validate warmth level
    (asserts! (and (>= warmth-level min-warmth-level)
                   (<= warmth-level max-warmth-level))
              err-invalid-warmth-level)
    
    ;; Update or create user profile
    (match (map-get? user-profiles caller)
      existing-profile
        ;; Update existing profile
        (begin
          (map-set user-profiles caller
            (merge existing-profile {
              current-warmth: warmth-level,
              last-sprint-block: current-block
            })
          )
          (map-set warmth-recordings
            { user: caller, block: current-block }
            {
              warmth: warmth-level,
              velocity-at-time: (get baseline-velocity existing-profile)
            }
          )
          (ok true)
        )
      ;; Create new profile
      (begin
        (map-set user-profiles caller {
          current-warmth: warmth-level,
          baseline-velocity: base-velocity,
          total-sprints: u0,
          average-latency: u0,
          last-sprint-block: current-block,
          registration-block: current-block,
          cumulative-velocity-loss: u0
        })
        (var-set active-users (+ (var-get active-users) u1))
        (ok true)
      )
    )
  )
)

;; Calculate velocity impact based on current warmth
(define-public (calculate-velocity-impact (warmth-level uint))
  (let
    (
      (caller tx-sender)
      (velocity-reduction (calculate-warmth-impact warmth-level))
      (adjusted-velocity (- base-velocity velocity-reduction))
    )
    ;; Validate warmth level
    (asserts! (and (>= warmth-level min-warmth-level)
                   (<= warmth-level max-warmth-level))
              err-invalid-warmth-level)
    
    ;; Update user profile with velocity impact
    (match (map-get? user-profiles caller)
      profile
        (begin
          (map-set user-profiles caller
            (merge profile {
              cumulative-velocity-loss: (+ (get cumulative-velocity-loss profile) velocity-reduction)
            })
          )
          (ok adjusted-velocity)
        )
      err-user-not-initialized
    )
  )
)

;; Start a new sprint with current warmth level
(define-public (start-sprint (initial-warmth uint))
  (let
    (
      (caller tx-sender)
      (current-block stacks-block-height)
    )
    (match (map-get? user-profiles caller)
      profile
        (let
          (
            (sprint-id (+ (get total-sprints profile) u1))
          )
          (map-set sprint-data
            { user: caller, sprint-id: sprint-id }
            {
              start-block: current-block,
              end-block: u0,
              warmth-level: initial-warmth,
              tasks-completed: u0,
              actual-velocity: u0,
              expected-velocity: base-velocity,
              latency-impact: u0
            }
          )
          (map-set user-profiles caller
            (merge profile {
              total-sprints: sprint-id,
              current-warmth: initial-warmth
            })
          )
          (var-set total-sprints (+ (var-get total-sprints) u1))
          (ok sprint-id)
        )
      err-user-not-initialized
    )
  )
)

;; Complete a sprint and calculate latency
(define-public (complete-sprint (sprint-id uint) (tasks-completed uint))
  (let
    (
      (caller tx-sender)
      (current-block stacks-block-height)
    )
    (match (map-get? sprint-data { user: caller, sprint-id: sprint-id })
      sprint
        (let
          (
            (duration (- current-block (get start-block sprint)))
            (actual-velocity (if (> duration u0)
                               (/ (* tasks-completed u100) duration)
                               u0))
            (expected-vel (get expected-velocity sprint))
            (latency (if (> expected-vel actual-velocity)
                       (- expected-vel actual-velocity)
                       u0))
          )
          (asserts! (> duration min-sprint-duration) err-invalid-sprint-duration)
          
          (map-set sprint-data { user: caller, sprint-id: sprint-id }
            (merge sprint {
              end-block: current-block,
              tasks-completed: tasks-completed,
              actual-velocity: actual-velocity,
              latency-impact: latency
            })
          )
          (unwrap! (update-latency-stats caller latency) err-calculation-error)
          (ok latency)
        )
      err-sprint-not-found
    )
  )
)

;; Reset user metrics for new measurement period
(define-public (reset-metrics)
  (let
    (
      (caller tx-sender)
    )
    (match (map-get? user-profiles caller)
      profile
        (begin
          (map-set user-profiles caller
            (merge profile {
              cumulative-velocity-loss: u0,
              average-latency: u0
            })
          )
          (ok true)
        )
      err-user-not-initialized
    )
  )
)

;; Toggle monitoring state (owner only)
(define-public (toggle-monitoring)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set monitoring-enabled (not (var-get monitoring-enabled)))
    (ok (var-get monitoring-enabled))
  )
)

;; read only functions
;;

;; Get user profile
(define-read-only (get-user-profile (user principal))
  (ok (map-get? user-profiles user))
)

;; Get sprint data
(define-read-only (get-sprint-data (user principal) (sprint-id uint))
  (ok (map-get? sprint-data { user: user, sprint-id: sprint-id }))
)

;; Get latency statistics
(define-read-only (get-latency-stats (user principal))
  (ok (map-get? latency-stats user))
)

;; Get current warmth recording
(define-read-only (get-warmth-at-block (user principal) (block uint))
  (ok (map-get? warmth-recordings { user: user, block: block }))
)

;; Get total number of sprints
(define-read-only (get-total-sprints)
  (ok (var-get total-sprints))
)

;; Get number of active users
(define-read-only (get-active-users)
  (ok (var-get active-users))
)

;; Check if monitoring is enabled
(define-read-only (is-monitoring-enabled)
  (ok (var-get monitoring-enabled))
)

;; Preview velocity impact for given warmth
(define-read-only (preview-velocity (warmth-level uint))
  (let
    (
      (velocity-reduction (calculate-warmth-impact warmth-level))
      (adjusted-velocity (- base-velocity velocity-reduction))
    )
    (ok adjusted-velocity)
  )
)

;; private functions
;;

;; Calculate warmth impact on velocity
(define-private (calculate-warmth-impact (warmth-level uint))
  (if (<= warmth-level ideal-warmth-level)
    ;; Below ideal: minimal impact
    (/ (* (- ideal-warmth-level warmth-level) max-velocity-reduction)
       (* u2 ideal-warmth-level))
    ;; Above ideal: increasing latency
    (let
      (
        (excess-warmth (- warmth-level ideal-warmth-level))
        (warmth-range (- max-warmth-level ideal-warmth-level))
      )
      (/ (* excess-warmth max-velocity-reduction) warmth-range)
    )
  )
)

;; Update latency statistics for user
(define-private (update-latency-stats (user principal) (new-latency uint))
  (match (map-get? latency-stats user)
    existing-stats
      (let
        (
          (new-count (+ (get total-measurements existing-stats) u1))
          (new-avg (/ (+ (* (get average-latency existing-stats) 
                           (get total-measurements existing-stats))
                        new-latency)
                     new-count))
        )
        (map-set latency-stats user {
          min-latency: (if (< new-latency (get min-latency existing-stats))
                          new-latency
                          (get min-latency existing-stats)),
          max-latency: (if (> new-latency (get max-latency existing-stats))
                          new-latency
                          (get max-latency existing-stats)),
          average-latency: new-avg,
          total-measurements: new-count
        })
        (ok true)
      )
    ;; Initialize stats
    (begin
      (map-set latency-stats user {
        min-latency: new-latency,
        max-latency: new-latency,
        average-latency: new-latency,
        total-measurements: u1
      })
      (ok true)
    )
  )
)

