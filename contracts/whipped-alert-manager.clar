;; Whipped Alert Manager
;; Fluffy, non-intrusive notifications
;; Manages configurable alerts, notifications, and maintenance windows

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-alert-exists (err u203))
(define-constant err-invalid-severity (err u204))
(define-constant err-invalid-threshold (err u205))
(define-constant err-alert-disabled (err u206))
(define-constant err-already-acknowledged (err u207))

;; Alert severity levels
(define-constant SEVERITY-INFO u1)
(define-constant SEVERITY-WARNING u2)
(define-constant SEVERITY-ERROR u3)
(define-constant SEVERITY-CRITICAL u4)

;; Notification channels
(define-constant CHANNEL-EMAIL u1)
(define-constant CHANNEL-SLACK u2)
(define-constant CHANNEL-WEBHOOK u3)
(define-constant CHANNEL-SMS u4)

;; Data Variables
(define-data-var alert-counter uint u0)
(define-data-var notification-counter uint u0)
(define-data-var total-alerts-triggered uint u0)
(define-data-var global-silence bool false)

;; Data Maps
(define-map alert-rules
  { alert-id: uint }
  {
    name: (string-ascii 64),
    description: (string-ascii 256),
    metric-name: (string-ascii 64),
    threshold-value: int,
    comparison-operator: (string-ascii 8),
    severity: uint,
    owner: principal,
    enabled: bool,
    created-at: uint
  }
)

(define-map alert-name-index
  { name: (string-ascii 64) }
  { alert-id: uint }
)

(define-map notification-channels
  { alert-id: uint, channel-type: uint }
  {
    endpoint: (string-ascii 256),
    enabled: bool,
    priority: uint
  }
)

(define-map alert-history
  { notification-id: uint }
  {
    alert-id: uint,
    triggered-at: uint,
    triggered-value: int,
    acknowledged: bool,
    acknowledged-by: (optional principal),
    acknowledged-at: (optional uint),
    resolved: bool,
    resolved-at: (optional uint)
  }
)

(define-map user-alert-count
  { owner: principal }
  { count: uint }
)

(define-map maintenance-windows
  { window-id: uint }
  {
    alert-id: uint,
    start-time: uint,
    end-time: uint,
    reason: (string-ascii 128),
    active: bool
  }
)

(define-map silence-rules
  { alert-id: uint }
  {
    silenced: bool,
    silenced-until: uint,
    silenced-by: principal,
    reason: (string-ascii 128)
  }
)

(define-map user-alerts
  { owner: principal, index: uint }
  { alert-id: uint }
)

;; Read-only functions

(define-read-only (get-alert-rule (alert-id uint))
  (map-get? alert-rules { alert-id: alert-id })
)

(define-read-only (get-alert-by-name (name (string-ascii 64)))
  (match (map-get? alert-name-index { name: name })
    entry (get-alert-rule (get alert-id entry))
    none
  )
)

(define-read-only (get-notification-channel (alert-id uint) (channel-type uint))
  (map-get? notification-channels { alert-id: alert-id, channel-type: channel-type })
)

(define-read-only (get-alert-history (notification-id uint))
  (map-get? alert-history { notification-id: notification-id })
)

(define-read-only (get-user-alert-count (user principal))
  (default-to { count: u0 }
    (map-get? user-alert-count { owner: user })
  )
)

(define-read-only (get-maintenance-window (window-id uint))
  (map-get? maintenance-windows { window-id: window-id })
)

(define-read-only (get-silence-rule (alert-id uint))
  (map-get? silence-rules { alert-id: alert-id })
)

(define-read-only (is-alert-silenced (alert-id uint) (current-time uint))
  (match (get-silence-rule alert-id)
    rule
      (and (get silenced rule)
           (< current-time (get silenced-until rule)))
    false
  )
)

(define-read-only (get-total-alerts-triggered)
  (var-get total-alerts-triggered)
)

(define-read-only (is-global-silence-enabled)
  (var-get global-silence)
)

;; Public functions

(define-public (create-alert-rule
    (name (string-ascii 64))
    (description (string-ascii 256))
    (metric-name (string-ascii 64))
    (threshold-value int)
    (comparison-operator (string-ascii 8))
    (severity uint)
  )
  (let
    (
      (alert-id (+ (var-get alert-counter) u1))
      (caller tx-sender)
      (user-count (get count (get-user-alert-count caller)))
    )
    ;; Validate severity
    (asserts! (and (>= severity SEVERITY-INFO)
                   (<= severity SEVERITY-CRITICAL))
              err-invalid-severity)
    
    ;; Check if alert name already exists
    (asserts! (is-none (map-get? alert-name-index { name: name }))
              err-alert-exists)
    
    ;; Create alert rule
    (map-set alert-rules
      { alert-id: alert-id }
      {
        name: name,
        description: description,
        metric-name: metric-name,
        threshold-value: threshold-value,
        comparison-operator: comparison-operator,
        severity: severity,
        owner: caller,
        enabled: true,
        created-at: stacks-block-height
      }
    )
    
    ;; Update index
    (map-set alert-name-index
      { name: name }
      { alert-id: alert-id }
    )
    
    ;; Update user alerts
    (map-set user-alerts
      { owner: caller, index: user-count }
      { alert-id: alert-id }
    )
    
    ;; Update user alert count
    (map-set user-alert-count
      { owner: caller }
      { count: (+ user-count u1) }
    )
    
    ;; Update counter
    (var-set alert-counter alert-id)
    
    (ok alert-id)
  )
)

(define-public (configure-notification-channel
    (alert-id uint)
    (channel-type uint)
    (endpoint (string-ascii 256))
    (priority uint)
  )
  (let
    (
      (alert (unwrap! (get-alert-rule alert-id) err-not-found))
    )
    ;; Check ownership
    (asserts! (is-eq tx-sender (get owner alert)) err-unauthorized)
    
    ;; Validate channel type
    (asserts! (and (>= channel-type CHANNEL-EMAIL)
                   (<= channel-type CHANNEL-SMS))
              err-invalid-threshold)
    
    ;; Configure channel
    (map-set notification-channels
      { alert-id: alert-id, channel-type: channel-type }
      {
        endpoint: endpoint,
        enabled: true,
        priority: priority
      }
    )
    
    (ok true)
  )
)

(define-public (trigger-alert (alert-id uint) (triggered-value int))
  (let
    (
      (alert (unwrap! (get-alert-rule alert-id) err-not-found))
      (notification-id (+ (var-get notification-counter) u1))
    )
    ;; Check if alert is enabled
    (asserts! (get enabled alert) err-alert-disabled)
    
    ;; Check if not globally silenced
    (asserts! (not (var-get global-silence)) err-alert-disabled)
    
    ;; Check if not individually silenced
    (asserts! (not (is-alert-silenced alert-id stacks-block-height)) err-alert-disabled)
    
    ;; Record in history
    (map-set alert-history
      { notification-id: notification-id }
      {
        alert-id: alert-id,
        triggered-at: stacks-block-height,
        triggered-value: triggered-value,
        acknowledged: false,
        acknowledged-by: none,
        acknowledged-at: none,
        resolved: false,
        resolved-at: none
      }
    )
    
    ;; Update counters
    (var-set notification-counter notification-id)
    (var-set total-alerts-triggered (+ (var-get total-alerts-triggered) u1))
    
    (ok notification-id)
  )
)

(define-public (acknowledge-alert (notification-id uint))
  (let
    (
      (history (unwrap! (get-alert-history notification-id) err-not-found))
    )
    ;; Check if already acknowledged
    (asserts! (not (get acknowledged history)) err-already-acknowledged)
    
    ;; Update history
    (map-set alert-history
      { notification-id: notification-id }
      (merge history {
        acknowledged: true,
        acknowledged-by: (some tx-sender),
        acknowledged-at: (some stacks-block-height)
      })
    )
    
    (ok true)
  )
)

(define-public (resolve-alert (notification-id uint))
  (let
    (
      (history (unwrap! (get-alert-history notification-id) err-not-found))
    )
    ;; Update history
    (map-set alert-history
      { notification-id: notification-id }
      (merge history {
        resolved: true,
        resolved-at: (some stacks-block-height)
      })
    )
    
    (ok true)
  )
)

(define-public (silence-alert
    (alert-id uint)
    (duration uint)
    (reason (string-ascii 128))
  )
  (let
    (
      (alert (unwrap! (get-alert-rule alert-id) err-not-found))
      (silence-until (+ stacks-block-height duration))
    )
    ;; Check ownership
    (asserts! (is-eq tx-sender (get owner alert)) err-unauthorized)
    
    ;; Set silence rule
    (map-set silence-rules
      { alert-id: alert-id }
      {
        silenced: true,
        silenced-until: silence-until,
        silenced-by: tx-sender,
        reason: reason
      }
    )
    
    (ok true)
  )
)

(define-public (unsilence-alert (alert-id uint))
  (let
    (
      (alert (unwrap! (get-alert-rule alert-id) err-not-found))
    )
    ;; Check ownership
    (asserts! (is-eq tx-sender (get owner alert)) err-unauthorized)
    
    ;; Remove silence
    (map-set silence-rules
      { alert-id: alert-id }
      {
        silenced: false,
        silenced-until: u0,
        silenced-by: tx-sender,
        reason: ""
      }
    )
    
    (ok true)
  )
)

(define-public (toggle-alert (alert-id uint))
  (let
    (
      (alert (unwrap! (get-alert-rule alert-id) err-not-found))
    )
    ;; Check ownership
    (asserts! (is-eq tx-sender (get owner alert)) err-unauthorized)
    
    ;; Toggle enabled state
    (map-set alert-rules
      { alert-id: alert-id }
      (merge alert { enabled: (not (get enabled alert)) })
    )
    
    (ok (not (get enabled alert)))
  )
)

(define-public (set-global-silence (enabled bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set global-silence enabled)
    (ok true)
  )
)

(define-public (update-alert-threshold (alert-id uint) (new-threshold int))
  (let
    (
      (alert (unwrap! (get-alert-rule alert-id) err-not-found))
    )
    ;; Check ownership
    (asserts! (is-eq tx-sender (get owner alert)) err-unauthorized)
    
    ;; Update threshold
    (map-set alert-rules
      { alert-id: alert-id }
      (merge alert { threshold-value: new-threshold })
    )
    
    (ok true)
  )
)

;; title: whipped-alert-manager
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

