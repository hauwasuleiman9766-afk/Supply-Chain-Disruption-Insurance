;; logistics-tracking-oracle
;; Real-time shipping and transportation delay monitoring system
;; Tracks GPS coordinates, delivery status, and delay metrics for supply chain insurance

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-INVALID-SHIPMENT (err u101))
(define-constant ERR-INVALID-COORDINATES (err u102))
(define-constant ERR-SHIPMENT-EXISTS (err u103))
(define-constant ERR-SHIPMENT-NOT-FOUND (err u104))
(define-constant ERR-INVALID-STATUS (err u105))
(define-constant ERR-DELAY-THRESHOLD-EXCEEDED (err u106))

;; Contract constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MAX-DELAY-HOURS u168) ;; 7 days max delay
(define-constant CRITICAL-DELAY-HOURS u72) ;; 3 days critical threshold
(define-constant COORDINATE-PRECISION u1000000) ;; 6 decimal places

;; Status constants
(define-constant STATUS-PENDING u0)
(define-constant STATUS-IN-TRANSIT u1)
(define-constant STATUS-DELAYED u2)
(define-constant STATUS-DELIVERED u3)
(define-constant STATUS-CANCELLED u4)

;; Data structures
(define-map shipments
    { shipment-id: (string-ascii 64) }
    {
        origin: { lat: int, lng: int },
        destination: { lat: int, lng: int },
        current-position: { lat: int, lng: int },
        status: uint,
        expected-delivery: uint,
        actual-delivery: (optional uint),
        delay-hours: uint,
        carrier: principal,
        insured-value: uint,
        created-at: uint,
        updated-at: uint
    }
)

;; Tracking data for detailed monitoring
(define-map tracking-history
    { shipment-id: (string-ascii 64), timestamp: uint }
    {
        position: { lat: int, lng: int },
        status: uint,
        notes: (string-ascii 256),
        recorded-by: principal
    }
)

;; Authorized carriers and oracles
(define-map authorized-carriers principal bool)
(define-map authorized-oracles principal bool)

;; Global metrics
(define-data-var total-shipments uint u0)
(define-data-var delayed-shipments uint u0)
(define-data-var average-delay-hours uint u0)

;; Events (using print for event logging)
(define-private (log-shipment-created (shipment-id (string-ascii 64)) (carrier principal))
    (print { event: "shipment-created", shipment-id: shipment-id, carrier: carrier })
)

(define-private (log-position-updated (shipment-id (string-ascii 64)) (lat int) (lng int))
    (print { event: "position-updated", shipment-id: shipment-id, lat: lat, lng: lng })
)

(define-private (log-status-changed (shipment-id (string-ascii 64)) (old-status uint) (new-status uint))
    (print { event: "status-changed", shipment-id: shipment-id, old-status: old-status, new-status: new-status })
)

;; Authorization functions
(define-public (authorize-carrier (carrier principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (map-set authorized-carriers carrier true)
        (ok true)
    )
)

(define-public (authorize-oracle (oracle principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (map-set authorized-oracles oracle true)
        (ok true)
    )
)

(define-public (revoke-carrier (carrier principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (map-delete authorized-carriers carrier)
        (ok true)
    )
)

;; Helper functions
(define-private (is-authorized-carrier (carrier principal))
    (default-to false (map-get? authorized-carriers carrier))
)

(define-private (is-authorized-oracle (oracle principal))
    (default-to false (map-get? authorized-oracles oracle))
)

(define-private (validate-coordinates (lat int) (lng int))
    (and 
        (>= lat (* -90 (to-int COORDINATE-PRECISION)))
        (<= lat (* 90 (to-int COORDINATE-PRECISION)))
        (>= lng (* -180 (to-int COORDINATE-PRECISION)))
        (<= lng (* 180 (to-int COORDINATE-PRECISION)))
    )
)

(define-private (calculate-delay (expected-delivery uint) (current-time uint))
    (if (> current-time expected-delivery)
        (/ (- current-time expected-delivery) u3600) ;; Convert seconds to hours
        u0
    )
)

;; Main tracking functions
(define-public (create-shipment 
    (shipment-id (string-ascii 64))
    (origin-lat int) (origin-lng int)
    (dest-lat int) (dest-lng int)
    (expected-delivery uint)
    (insured-value uint)
)
    (let (
        (current-time burn-block-height)
    )
        (asserts! (is-authorized-carrier tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (is-none (map-get? shipments { shipment-id: shipment-id })) ERR-SHIPMENT-EXISTS)
        (asserts! (validate-coordinates origin-lat origin-lng) ERR-INVALID-COORDINATES)
        (asserts! (validate-coordinates dest-lat dest-lng) ERR-INVALID-COORDINATES)
        (asserts! (> expected-delivery current-time) ERR-INVALID-SHIPMENT)
        
        ;; Create shipment record
        (map-set shipments
            { shipment-id: shipment-id }
            {
                origin: { lat: origin-lat, lng: origin-lng },
                destination: { lat: dest-lat, lng: dest-lng },
                current-position: { lat: origin-lat, lng: origin-lng },
                status: STATUS-PENDING,
                expected-delivery: expected-delivery,
                actual-delivery: none,
                delay-hours: u0,
                carrier: tx-sender,
                insured-value: insured-value,
                created-at: current-time,
                updated-at: current-time
            }
        )
        
        ;; Update global metrics
        (var-set total-shipments (+ (var-get total-shipments) u1))
        
        ;; Log event
        (log-shipment-created shipment-id tx-sender)
        
        (ok shipment-id)
    )
)

(define-public (update-position 
    (shipment-id (string-ascii 64))
    (lat int) (lng int)
    (notes (string-ascii 256))
)
    (let (
        (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) ERR-SHIPMENT-NOT-FOUND))
        (current-time burn-block-height)
        (is-carrier (is-eq tx-sender (get carrier shipment)))
        (is-oracle (is-authorized-oracle tx-sender))
    )
        (asserts! (or is-carrier is-oracle) ERR-NOT-AUTHORIZED)
        (asserts! (validate-coordinates lat lng) ERR-INVALID-COORDINATES)
        
        ;; Update shipment position
        (map-set shipments
            { shipment-id: shipment-id }
            (merge shipment {
                current-position: { lat: lat, lng: lng },
                updated-at: current-time
            })
        )
        
        ;; Record tracking history
        (map-set tracking-history
            { shipment-id: shipment-id, timestamp: current-time }
            {
                position: { lat: lat, lng: lng },
                status: (get status shipment),
                notes: notes,
                recorded-by: tx-sender
            }
        )
        
        ;; Log event
        (log-position-updated shipment-id lat lng)
        
        (ok true)
    )
)

(define-public (update-status 
    (shipment-id (string-ascii 64))
    (new-status uint)
)
    (let (
        (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) ERR-SHIPMENT-NOT-FOUND))
        (current-time burn-block-height)
        (old-status (get status shipment))
        (delay-hours (calculate-delay (get expected-delivery shipment) current-time))
        (is-carrier (is-eq tx-sender (get carrier shipment)))
        (is-oracle (is-authorized-oracle tx-sender))
    )
        (asserts! (or is-carrier is-oracle) ERR-NOT-AUTHORIZED)
        (asserts! (<= new-status STATUS-CANCELLED) ERR-INVALID-STATUS)
        
        ;; Update shipment status and delay
        (map-set shipments
            { shipment-id: shipment-id }
            (merge shipment {
                status: new-status,
                delay-hours: delay-hours,
                actual-delivery: (if (is-eq new-status STATUS-DELIVERED) (some current-time) none),
                updated-at: current-time
            })
        )
        
        ;; Update delayed shipments counter
        (if (and (is-eq old-status STATUS-IN-TRANSIT) (is-eq new-status STATUS-DELAYED))
            (var-set delayed-shipments (+ (var-get delayed-shipments) u1))
            true
        )
        
        ;; Log event
        (log-status-changed shipment-id old-status new-status)
        
        (ok true)
    )
)

;; Query functions
(define-read-only (get-shipment (shipment-id (string-ascii 64)))
    (map-get? shipments { shipment-id: shipment-id })
)

(define-read-only (get-tracking-entry (shipment-id (string-ascii 64)) (timestamp uint))
    (map-get? tracking-history { shipment-id: shipment-id, timestamp: timestamp })
)

(define-read-only (is-delayed (shipment-id (string-ascii 64)))
    (match (map-get? shipments { shipment-id: shipment-id })
        shipment (> (get delay-hours shipment) u0)
        false
    )
)

(define-read-only (is-critically-delayed (shipment-id (string-ascii 64)))
    (match (map-get? shipments { shipment-id: shipment-id })
        shipment (>= (get delay-hours shipment) CRITICAL-DELAY-HOURS)
        false
    )
)

(define-read-only (get-delay-hours (shipment-id (string-ascii 64)))
    (match (map-get? shipments { shipment-id: shipment-id })
        shipment (get delay-hours shipment)
        u0
    )
)

(define-read-only (get-global-metrics)
    {
        total-shipments: (var-get total-shipments),
        delayed-shipments: (var-get delayed-shipments),
        average-delay-hours: (var-get average-delay-hours)
    }
)
