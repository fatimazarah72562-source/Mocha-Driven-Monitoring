;; Cocoa Metric Collector
;; Sweetens raw metrics with flavor profiles
;; Collects, stores, and manages time-series metrics data with metadata tags

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-metric-type (err u102))
(define-constant err-invalid-timestamp (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-metric-exists (err u105))
(define-constant err-invalid-value (err u106))

;; Metric types
(define-constant METRIC-TYPE-GAUGE u1)
(define-constant METRIC-TYPE-COUNTER u2)
(define-constant METRIC-TYPE-HISTOGRAM u3)

;; Data Variables
(define-data-var metric-counter uint u0)
(define-data-var total-metrics-stored uint u0)
(define-data-var retention-period uint u2592000) ;; 30 days in seconds

;; Data Maps
(define-map metrics
  { metric-id: uint }
  {
    name: (string-ascii 64),
    metric-type: uint,
    value: int,
    timestamp: uint,
    owner: principal,
    flavor-profile: (string-ascii 32),
    tags: (list 5 (string-ascii 32)),
    active: bool
  }
)

(define-map metric-name-index
  { name: (string-ascii 64) }
  { metric-id: uint }
)

(define-map user-metrics
  { owner: principal, index: uint }
  { metric-id: uint }
)

(define-map user-metric-count
  { owner: principal }
  { count: uint }
)

(define-map aggregation-rules
  { metric-id: uint }
  {
    aggregation-type: (string-ascii 16),
    window-size: uint,
    enabled: bool
  }
)

(define-map flavor-profiles
  { profile-name: (string-ascii 32) }
  {
    description: (string-ascii 128),
    color-code: (string-ascii 7),
    icon: (string-ascii 16)
  }
)

;; Read-only functions

(define-read-only (get-metric (metric-id uint))
  (map-get? metrics { metric-id: metric-id })
)

(define-read-only (get-metric-by-name (name (string-ascii 64)))
  (match (map-get? metric-name-index { name: name })
    entry (get-metric (get metric-id entry))
    none
  )
)

(define-read-only (get-user-metric-count (user principal))
  (default-to { count: u0 }
    (map-get? user-metric-count { owner: user })
  )
)

(define-read-only (get-user-metric-at-index (user principal) (index uint))
  (match (map-get? user-metrics { owner: user, index: index })
    entry (get-metric (get metric-id entry))
    none
  )
)

(define-read-only (get-total-metrics)
  (var-get total-metrics-stored)
)

(define-read-only (get-retention-period)
  (var-get retention-period)
)

(define-read-only (get-aggregation-rule (metric-id uint))
  (map-get? aggregation-rules { metric-id: metric-id })
)

(define-read-only (get-flavor-profile (profile-name (string-ascii 32)))
  (map-get? flavor-profiles { profile-name: profile-name })
)

(define-read-only (is-metric-expired (metric-id uint) (current-time uint))
  (match (get-metric metric-id)
    metric
      (let ((expiry-time (+ (get timestamp metric) (var-get retention-period))))
        (> current-time expiry-time)
      )
    false
  )
)

;; Public functions

(define-public (record-metric
    (name (string-ascii 64))
    (metric-type uint)
    (value int)
    (timestamp uint)
    (flavor-profile (string-ascii 32))
    (tags (list 5 (string-ascii 32)))
  )
  (let
    (
      (metric-id (+ (var-get metric-counter) u1))
      (caller tx-sender)
      (user-count (get count (get-user-metric-count caller)))
    )
    ;; Validate metric type
    (asserts! (or (is-eq metric-type METRIC-TYPE-GAUGE)
                  (or (is-eq metric-type METRIC-TYPE-COUNTER)
                      (is-eq metric-type METRIC-TYPE-HISTOGRAM)))
              err-invalid-metric-type)
    
    ;; Validate timestamp
    (asserts! (> timestamp u0) err-invalid-timestamp)
    
    ;; Check if metric name already exists
    (asserts! (is-none (map-get? metric-name-index { name: name }))
              err-metric-exists)
    
    ;; Store metric
    (map-set metrics
      { metric-id: metric-id }
      {
        name: name,
        metric-type: metric-type,
        value: value,
        timestamp: timestamp,
        owner: caller,
        flavor-profile: flavor-profile,
        tags: tags,
        active: true
      }
    )
    
    ;; Update index
    (map-set metric-name-index
      { name: name }
      { metric-id: metric-id }
    )
    
    ;; Update user metrics
    (map-set user-metrics
      { owner: caller, index: user-count }
      { metric-id: metric-id }
    )
    
    ;; Update user metric count
    (map-set user-metric-count
      { owner: caller }
      { count: (+ user-count u1) }
    )
    
    ;; Update counters
    (var-set metric-counter metric-id)
    (var-set total-metrics-stored (+ (var-get total-metrics-stored) u1))
    
    (ok metric-id)
  )
)

(define-public (update-metric-value (metric-id uint) (new-value int) (new-timestamp uint))
  (let
    (
      (metric (unwrap! (get-metric metric-id) err-not-found))
    )
    ;; Check ownership
    (asserts! (is-eq tx-sender (get owner metric)) err-unauthorized)
    
    ;; Validate timestamp
    (asserts! (>= new-timestamp (get timestamp metric)) err-invalid-timestamp)
    
    ;; Update metric
    (map-set metrics
      { metric-id: metric-id }
      (merge metric {
        value: new-value,
        timestamp: new-timestamp
      })
    )
    
    (ok true)
  )
)

(define-public (deactivate-metric (metric-id uint))
  (let
    (
      (metric (unwrap! (get-metric metric-id) err-not-found))
    )
    ;; Check ownership
    (asserts! (is-eq tx-sender (get owner metric)) err-unauthorized)
    
    ;; Deactivate
    (map-set metrics
      { metric-id: metric-id }
      (merge metric { active: false })
    )
    
    (ok true)
  )
)

(define-public (set-aggregation-rule
    (metric-id uint)
    (aggregation-type (string-ascii 16))
    (window-size uint)
  )
  (let
    (
      (metric (unwrap! (get-metric metric-id) err-not-found))
    )
    ;; Check ownership
    (asserts! (is-eq tx-sender (get owner metric)) err-unauthorized)
    
    ;; Set aggregation rule
    (map-set aggregation-rules
      { metric-id: metric-id }
      {
        aggregation-type: aggregation-type,
        window-size: window-size,
        enabled: true
      }
    )
    
    (ok true)
  )
)

(define-public (register-flavor-profile
    (profile-name (string-ascii 32))
    (description (string-ascii 128))
    (color-code (string-ascii 7))
    (icon (string-ascii 16))
  )
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set flavor-profiles
      { profile-name: profile-name }
      {
        description: description,
        color-code: color-code,
        icon: icon
      }
    )
    
    (ok true)
  )
)

(define-public (set-retention-period (new-period uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set retention-period new-period)
    (ok true)
  )
)

(define-public (increment-counter-metric (metric-id uint) (increment int))
  (let
    (
      (metric (unwrap! (get-metric metric-id) err-not-found))
      (current-value (get value metric))
    )
    ;; Check ownership
    (asserts! (is-eq tx-sender (get owner metric)) err-unauthorized)
    
    ;; Verify it's a counter type
    (asserts! (is-eq (get metric-type metric) METRIC-TYPE-COUNTER) err-invalid-metric-type)
    
    ;; Validate increment is positive
    (asserts! (> increment 0) err-invalid-value)
    
    ;; Update value
    (map-set metrics
      { metric-id: metric-id }
      (merge metric {
        value: (+ current-value increment),
        timestamp: stacks-block-height
      })
    )
    
    (ok (+ current-value increment))
  )
)

;; Initialize default flavor profiles
(map-set flavor-profiles
  { profile-name: "chocolate" }
  {
    description: "Rich and robust metrics with deep insights",
    color-code: "#3E2723",
    icon: "CHOC"
  }
)

(map-set flavor-profiles
  { profile-name: "vanilla" }
  {
    description: "Classic and clean metrics for standard monitoring",
    color-code: "#F3E5AB",
    icon: "VANI"
  }
)

(map-set flavor-profiles
  { profile-name: "mocha" }
  {
    description: "Balanced blend of performance and observability",
    color-code: "#6F4E37",
    icon: "MOCHA"
  }
)

;; title: cocoa-metric-collector
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

