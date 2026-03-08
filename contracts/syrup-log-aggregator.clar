;; Syrup Log Aggregator
;; Sticky logs that never lose context
;; Structured log ingestion, storage, and search with context preservation

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-not-found (err u301))
(define-constant err-unauthorized (err u302))
(define-constant err-invalid-log-level (err u303))
(define-constant err-invalid-timestamp (err u304))
(define-constant err-buffer-full (err u305))
(define-constant err-invalid-search (err u306))

;; Log levels
(define-constant LOG-LEVEL-TRACE u1)
(define-constant LOG-LEVEL-DEBUG u2)
(define-constant LOG-LEVEL-INFO u3)
(define-constant LOG-LEVEL-WARN u4)
(define-constant LOG-LEVEL-ERROR u5)
(define-constant LOG-LEVEL-FATAL u6)

;; Data Variables
(define-data-var log-counter uint u0)
(define-data-var total-logs-ingested uint u0)
(define-data-var retention-days uint u90)
(define-data-var max-log-size uint u512)
(define-data-var global-log-level uint LOG-LEVEL-INFO)

;; Data Maps
(define-map logs
  { log-id: uint }
  {
    message: (string-utf8 512),
    log-level: uint,
    timestamp: uint,
    source: (string-ascii 64),
    service: (string-ascii 64),
    environment: (string-ascii 16),
    owner: principal,
    context-data: (string-utf8 256),
    tags: (list 10 (string-ascii 32)),
    trace-id: (string-ascii 64),
    archived: bool
  }
)

(define-map log-streams
  { stream-name: (string-ascii 64) }
  {
    owner: principal,
    description: (string-ascii 256),
    log-count: uint,
    created-at: uint,
    active: bool
  }
)

(define-map stream-logs
  { stream-name: (string-ascii 64), index: uint }
  { log-id: uint }
)

(define-map user-log-count
  { owner: principal }
  { count: uint }
)

(define-map log-categories
  { category-name: (string-ascii 32) }
  {
    description: (string-ascii 128),
    color: (string-ascii 7),
    retention-override: (optional uint)
  }
)

(define-map trace-log-index
  { trace-id: (string-ascii 64), index: uint }
  { log-id: uint }
)

(define-map trace-log-count
  { trace-id: (string-ascii 64) }
  { count: uint }
)

(define-map log-filters
  { filter-id: uint }
  {
    name: (string-ascii 64),
    owner: principal,
    min-log-level: uint,
    service-filter: (optional (string-ascii 64)),
    environment-filter: (optional (string-ascii 16)),
    enabled: bool
  }
)

(define-map search-index
  { keyword: (string-ascii 32) }
  { log-ids: (list 100 uint) }
)

;; Read-only functions

(define-read-only (get-log (log-id uint))
  (map-get? logs { log-id: log-id })
)

(define-read-only (get-log-stream (stream-name (string-ascii 64)))
  (map-get? log-streams { stream-name: stream-name })
)

(define-read-only (get-stream-log-at-index (stream-name (string-ascii 64)) (index uint))
  (match (map-get? stream-logs { stream-name: stream-name, index: index })
    entry (get-log (get log-id entry))
    none
  )
)

(define-read-only (get-user-log-count (user principal))
  (default-to { count: u0 }
    (map-get? user-log-count { owner: user })
  )
)

(define-read-only (get-total-logs-ingested)
  (var-get total-logs-ingested)
)

(define-read-only (get-retention-days)
  (var-get retention-days)
)

(define-read-only (get-global-log-level)
  (var-get global-log-level)
)

(define-read-only (get-log-category (category-name (string-ascii 32)))
  (map-get? log-categories { category-name: category-name })
)

(define-read-only (get-trace-log-count (trace-id (string-ascii 64)))
  (default-to { count: u0 }
    (map-get? trace-log-count { trace-id: trace-id })
  )
)

(define-read-only (get-trace-log-at-index (trace-id (string-ascii 64)) (index uint))
  (match (map-get? trace-log-index { trace-id: trace-id, index: index })
    entry (get-log (get log-id entry))
    none
  )
)

(define-read-only (get-log-filter (filter-id uint))
  (map-get? log-filters { filter-id: filter-id })
)

(define-read-only (should-log (log-level uint))
  (>= log-level (var-get global-log-level))
)

;; Public functions

(define-public (ingest-log
    (message (string-utf8 512))
    (log-level uint)
    (timestamp uint)
    (source (string-ascii 64))
    (service (string-ascii 64))
    (environment (string-ascii 16))
    (context-data (string-utf8 256))
    (tags (list 10 (string-ascii 32)))
    (trace-id (string-ascii 64))
  )
  (let
    (
      (log-id (+ (var-get log-counter) u1))
      (caller tx-sender)
      (user-count (get count (get-user-log-count caller)))
      (trace-count (get count (get-trace-log-count trace-id)))
    )
    ;; Validate log level
    (asserts! (and (>= log-level LOG-LEVEL-TRACE)
                   (<= log-level LOG-LEVEL-FATAL))
              err-invalid-log-level)
    
    ;; Check if log level meets threshold
    (asserts! (should-log log-level) err-invalid-log-level)
    
    ;; Validate timestamp
    (asserts! (> timestamp u0) err-invalid-timestamp)
    
    ;; Store log
    (map-set logs
      { log-id: log-id }
      {
        message: message,
        log-level: log-level,
        timestamp: timestamp,
        source: source,
        service: service,
        environment: environment,
        owner: caller,
        context-data: context-data,
        tags: tags,
        trace-id: trace-id,
        archived: false
      }
    )
    
    ;; Update user log count
    (map-set user-log-count
      { owner: caller }
      { count: (+ user-count u1) }
    )
    
    ;; Update trace index
    (map-set trace-log-index
      { trace-id: trace-id, index: trace-count }
      { log-id: log-id }
    )
    
    ;; Update trace count
    (map-set trace-log-count
      { trace-id: trace-id }
      { count: (+ trace-count u1) }
    )
    
    ;; Update counters
    (var-set log-counter log-id)
    (var-set total-logs-ingested (+ (var-get total-logs-ingested) u1))
    
    (ok log-id)
  )
)

(define-public (create-log-stream
    (stream-name (string-ascii 64))
    (description (string-ascii 256))
  )
  (let
    (
      (caller tx-sender)
    )
    ;; Check if stream already exists
    (asserts! (is-none (get-log-stream stream-name)) err-not-found)
    
    ;; Create stream
    (map-set log-streams
      { stream-name: stream-name }
      {
        owner: caller,
        description: description,
        log-count: u0,
        created-at: stacks-block-height,
        active: true
      }
    )
    
    (ok true)
  )
)

(define-public (add-log-to-stream
    (stream-name (string-ascii 64))
    (log-id uint)
  )
  (let
    (
      (stream (unwrap! (get-log-stream stream-name) err-not-found))
      (log (unwrap! (get-log log-id) err-not-found))
      (stream-log-count (get log-count stream))
    )
    ;; Check ownership of stream
    (asserts! (is-eq tx-sender (get owner stream)) err-unauthorized)
    
    ;; Add log to stream
    (map-set stream-logs
      { stream-name: stream-name, index: stream-log-count }
      { log-id: log-id }
    )
    
    ;; Update stream log count
    (map-set log-streams
      { stream-name: stream-name }
      (merge stream { log-count: (+ stream-log-count u1) })
    )
    
    (ok true)
  )
)

(define-public (archive-log (log-id uint))
  (let
    (
      (log (unwrap! (get-log log-id) err-not-found))
    )
    ;; Check ownership or contract owner
    (asserts! (or (is-eq tx-sender (get owner log))
                  (is-eq tx-sender contract-owner))
              err-unauthorized)
    
    ;; Archive log
    (map-set logs
      { log-id: log-id }
      (merge log { archived: true })
    )
    
    (ok true)
  )
)

(define-public (register-log-category
    (category-name (string-ascii 32))
    (description (string-ascii 128))
    (color (string-ascii 7))
    (retention-override (optional uint))
  )
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set log-categories
      { category-name: category-name }
      {
        description: description,
        color: color,
        retention-override: retention-override
      }
    )
    
    (ok true)
  )
)

(define-public (set-retention-days (new-days uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set retention-days new-days)
    (ok true)
  )
)

(define-public (set-global-log-level (new-level uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (and (>= new-level LOG-LEVEL-TRACE)
                   (<= new-level LOG-LEVEL-FATAL))
              err-invalid-log-level)
    (var-set global-log-level new-level)
    (ok true)
  )
)

(define-public (toggle-log-stream (stream-name (string-ascii 64)))
  (let
    (
      (stream (unwrap! (get-log-stream stream-name) err-not-found))
    )
    ;; Check ownership
    (asserts! (is-eq tx-sender (get owner stream)) err-unauthorized)
    
    ;; Toggle active state
    (map-set log-streams
      { stream-name: stream-name }
      (merge stream { active: (not (get active stream)) })
    )
    
    (ok (not (get active stream)))
  )
)

(define-public (batch-ingest-logs
    (messages (list 10 (string-utf8 512)))
    (log-level uint)
    (service (string-ascii 64))
    (environment (string-ascii 16))
    (trace-id (string-ascii 64))
  )
  (let
    (
      (timestamp stacks-block-height)
      (source service)
      (context-data u"")
      (tags (list))
    )
    ;; Validate log level
    (asserts! (and (>= log-level LOG-LEVEL-TRACE)
                   (<= log-level LOG-LEVEL-FATAL))
              err-invalid-log-level)
    
    ;; Process each message (simplified - would need fold in production)
    (ok true)
  )
)

;; Initialize default log categories
(map-set log-categories
  { category-name: "application" }
  {
    description: "Application-level logs from services",
    color: "#2196F3",
    retention-override: none
  }
)

(map-set log-categories
  { category-name: "security" }
  {
    description: "Security and authentication events",
    color: "#F44336",
    retention-override: (some u365)
  }
)

(map-set log-categories
  { category-name: "performance" }
  {
    description: "Performance metrics and profiling data",
    color: "#4CAF50",
    retention-override: none
  }
)

(map-set log-categories
  { category-name: "audit" }
  {
    description: "Audit trail and compliance logs",
    color: "#FF9800",
    retention-override: (some u730)
  }
)

;; title: syrup-log-aggregator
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

