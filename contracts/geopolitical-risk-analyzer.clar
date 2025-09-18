;; geopolitical-risk-analyzer
;; Political instability and trade restriction impact assessment system
;; Analyzes regional stability, sanctions, and policy changes affecting supply chains

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-INVALID-REGION (err u201))
(define-constant ERR-INVALID-RISK-LEVEL (err u202))
(define-constant ERR-REGION-EXISTS (err u203))
(define-constant ERR-REGION-NOT-FOUND (err u204))
(define-constant ERR-INVALID-ASSESSMENT (err u205))
(define-constant ERR-INSUFFICIENT-DATA (err u206))

;; Contract constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MAX-RISK-LEVEL u100) ;; 0-100 scale
(define-constant HIGH-RISK-THRESHOLD u70)
(define-constant CRITICAL-RISK-THRESHOLD u85)
(define-constant MAX-REGIONS u200)

;; Risk level constants
(define-constant RISK-LOW u0)
(define-constant RISK-MEDIUM u1)
(define-constant RISK-HIGH u2)
(define-constant RISK-CRITICAL u3)

;; Assessment type constants
(define-constant ASSESSMENT-POLITICAL u0)
(define-constant ASSESSMENT-ECONOMIC u1)
(define-constant ASSESSMENT-TRADE u2)
(define-constant ASSESSMENT-SECURITY u3)
(define-constant ASSESSMENT-SANCTIONS u4)

;; Regional risk data
(define-map regional-risks
    { region: (string-ascii 64) }
    {
        political-stability: uint,
        economic-stability: uint,
        trade-freedom: uint,
        security-level: uint,
        sanctions-risk: uint,
        overall-risk: uint,
        risk-category: uint,
        last-updated: uint,
        assessment-count: uint,
        data-sources: uint
    }
)

;; Risk assessments history
(define-map risk-assessments
    { region: (string-ascii 64), timestamp: uint, assessment-type: uint }
    {
        risk-score: uint,
        confidence-level: uint,
        data-sources: (list 10 (string-ascii 128)),
        analyst: principal,
        notes: (string-ascii 512),
        factors: (list 5 (string-ascii 256))
    }
)

;; Trade route risk mapping
(define-map trade-routes
    { route-id: (string-ascii 64) }
    {
        origin-region: (string-ascii 64),
        destination-region: (string-ascii 64),
        transit-regions: (list 10 (string-ascii 64)),
        combined-risk: uint,
        route-status: uint,
        created-at: uint,
        updated-at: uint
    }
)

;; Authorized analysts and data sources
(define-map authorized-analysts principal bool)
(define-map trusted-data-sources (string-ascii 128) uint) ;; reliability score

;; Global risk metrics
(define-data-var total-regions uint u0)
(define-data-var high-risk-regions uint u0)
(define-data-var critical-risk-regions uint u0)
(define-data-var global-risk-average uint u0)

;; Events for risk monitoring
(define-private (log-risk-assessment (region (string-ascii 64)) (risk-level uint) (analyst principal))
    (print { event: "risk-assessed", region: region, risk-level: risk-level, analyst: analyst })
)

(define-private (log-risk-escalation (region (string-ascii 64)) (old-level uint) (new-level uint))
    (print { event: "risk-escalated", region: region, old-level: old-level, new-level: new-level })
)

(define-private (log-sanctions-alert (region (string-ascii 64)) (sanctions-risk uint))
    (print { event: "sanctions-alert", region: region, sanctions-risk: sanctions-risk })
)

;; Authorization functions
(define-public (authorize-analyst (analyst principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (map-set authorized-analysts analyst true)
        (ok true)
    )
)

(define-public (revoke-analyst (analyst principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (map-delete authorized-analysts analyst)
        (ok true)
    )
)

(define-public (add-data-source (source (string-ascii 128)) (reliability uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (asserts! (<= reliability u100) ERR-INVALID-ASSESSMENT)
        (map-set trusted-data-sources source reliability)
        (ok true)
    )
)

;; Helper functions
(define-private (is-authorized-analyst (analyst principal))
    (default-to false (map-get? authorized-analysts analyst))
)

(define-private (validate-risk-level (risk uint))
    (<= risk MAX-RISK-LEVEL)
)

(define-private (calculate-risk-category (overall-risk uint))
    (if (>= overall-risk CRITICAL-RISK-THRESHOLD)
        RISK-CRITICAL
        (if (>= overall-risk HIGH-RISK-THRESHOLD)
            RISK-HIGH
            (if (>= overall-risk u30)
                RISK-MEDIUM
                RISK-LOW
            )
        )
    )
)

(define-private (calculate-overall-risk (political uint) (economic uint) (trade uint) (security uint) (sanctions uint))
    (let (
        ;; Weighted average calculation
        (weighted-score (+ 
            (* political u3) ;; 30% weight
            (* economic u2) ;; 20% weight
            (* trade u2)    ;; 20% weight
            (* security u2) ;; 20% weight
            (* sanctions u1) ;; 10% weight
        ))
    )
        (/ weighted-score u10)
    )
)

;; Main risk assessment functions
(define-public (create-regional-assessment
    (region (string-ascii 64))
    (political-stability uint)
    (economic-stability uint)
    (trade-freedom uint)
    (security-level uint)
    (sanctions-risk uint)
)
    (let (
        (current-time burn-block-height)
        (overall-risk (calculate-overall-risk political-stability economic-stability trade-freedom security-level sanctions-risk))
        (risk-category (calculate-risk-category overall-risk))
    )
        (asserts! (is-authorized-analyst tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (validate-risk-level political-stability) ERR-INVALID-RISK-LEVEL)
        (asserts! (validate-risk-level economic-stability) ERR-INVALID-RISK-LEVEL)
        (asserts! (validate-risk-level trade-freedom) ERR-INVALID-RISK-LEVEL)
        (asserts! (validate-risk-level security-level) ERR-INVALID-RISK-LEVEL)
        (asserts! (validate-risk-level sanctions-risk) ERR-INVALID-RISK-LEVEL)
        
        ;; Check if this is a new region
        (let (
            (existing-region (map-get? regional-risks { region: region }))
            (is-new-region (is-none existing-region))
        )
            ;; Update regional risk data
            (map-set regional-risks
                { region: region }
                {
                    political-stability: political-stability,
                    economic-stability: economic-stability,
                    trade-freedom: trade-freedom,
                    security-level: security-level,
                    sanctions-risk: sanctions-risk,
                    overall-risk: overall-risk,
                    risk-category: risk-category,
                    last-updated: current-time,
                    assessment-count: (if is-new-region u1 (+ (get assessment-count (unwrap-panic existing-region)) u1)),
                    data-sources: u1
                }
            )
            
            ;; Update global metrics if new region
            (if is-new-region
                (begin
                    (var-set total-regions (+ (var-get total-regions) u1))
                    (if (>= overall-risk HIGH-RISK-THRESHOLD)
                        (var-set high-risk-regions (+ (var-get high-risk-regions) u1))
                        true
                    )
                    (if (>= overall-risk CRITICAL-RISK-THRESHOLD)
                        (var-set critical-risk-regions (+ (var-get critical-risk-regions) u1))
                        true
                    )
                )
                true
            )
            
            ;; Log assessment
            (log-risk-assessment region overall-risk tx-sender)
            
            ;; Alert on high sanctions risk
            (if (>= sanctions-risk HIGH-RISK-THRESHOLD)
                (begin
                    (log-sanctions-alert region sanctions-risk)
                    true
                )
                true
            )
            
            (ok region)
        )
    )
)

(define-public (update-risk-assessment
    (region (string-ascii 64))
    (assessment-type uint)
    (risk-score uint)
    (confidence-level uint)
    (data-sources (list 10 (string-ascii 128)))
    (notes (string-ascii 512))
    (factors (list 5 (string-ascii 256)))
)
    (let (
        (current-time burn-block-height)
        (existing-region (unwrap! (map-get? regional-risks { region: region }) ERR-REGION-NOT-FOUND))
        (old-risk (get overall-risk existing-region))
    )
        (asserts! (is-authorized-analyst tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (<= assessment-type ASSESSMENT-SANCTIONS) ERR-INVALID-ASSESSMENT)
        (asserts! (validate-risk-level risk-score) ERR-INVALID-RISK-LEVEL)
        (asserts! (validate-risk-level confidence-level) ERR-INVALID-RISK-LEVEL)
        
        ;; Record detailed assessment
        (map-set risk-assessments
            { region: region, timestamp: current-time, assessment-type: assessment-type }
            {
                risk-score: risk-score,
                confidence-level: confidence-level,
                data-sources: data-sources,
                analyst: tx-sender,
                notes: notes,
                factors: factors
            }
        )
        
        ;; Update specific risk component
        (let (
            (updated-region (merge existing-region {
                last-updated: current-time,
                assessment-count: (+ (get assessment-count existing-region) u1)
            }))
        )
            ;; Update appropriate risk component based on assessment type
            (let (
                (final-region (if (is-eq assessment-type ASSESSMENT-POLITICAL)
                    (merge updated-region { political-stability: risk-score })
                    (if (is-eq assessment-type ASSESSMENT-ECONOMIC)
                        (merge updated-region { economic-stability: risk-score })
                        (if (is-eq assessment-type ASSESSMENT-TRADE)
                            (merge updated-region { trade-freedom: risk-score })
                            (if (is-eq assessment-type ASSESSMENT-SECURITY)
                                (merge updated-region { security-level: risk-score })
                                (merge updated-region { sanctions-risk: risk-score })
                            )
                        )
                    )
                ))
                ;; Recalculate overall risk
                (new-overall-risk (calculate-overall-risk
                    (get political-stability final-region)
                    (get economic-stability final-region)
                    (get trade-freedom final-region)
                    (get security-level final-region)
                    (get sanctions-risk final-region)
                ))
                (new-risk-category (calculate-risk-category new-overall-risk))
            )
                ;; Save updated regional data
                (map-set regional-risks
                    { region: region }
                    (merge final-region {
                        overall-risk: new-overall-risk,
                        risk-category: new-risk-category
                    })
                )
                
                ;; Log risk escalation if significant change
                (if (> new-overall-risk (+ old-risk u10))
                    (begin
                        (log-risk-escalation region old-risk new-overall-risk)
                        true
                    )
                    true
                )
                
                (ok true)
            )
        )
    )
)

(define-public (create-trade-route
    (route-id (string-ascii 64))
    (origin-region (string-ascii 64))
    (destination-region (string-ascii 64))
    (transit-regions (list 10 (string-ascii 64)))
)
    (let (
        (current-time burn-block-height)
        (origin-risk (match (map-get? regional-risks { region: origin-region })
            region-data (get overall-risk region-data)
            u50 ;; Default medium risk if no data
        ))
        (dest-risk (match (map-get? regional-risks { region: destination-region })
            region-data (get overall-risk region-data)
            u50
        ))
        ;; Simplified combined risk calculation
        (combined-risk (+ (/ origin-risk u2) (/ dest-risk u2)))
    )
        (asserts! (is-authorized-analyst tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (is-none (map-get? trade-routes { route-id: route-id })) ERR-REGION-EXISTS)
        
        (map-set trade-routes
            { route-id: route-id }
            {
                origin-region: origin-region,
                destination-region: destination-region,
                transit-regions: transit-regions,
                combined-risk: combined-risk,
                route-status: u1, ;; Active
                created-at: current-time,
                updated-at: current-time
            }
        )
        
        (ok route-id)
    )
)

;; Query functions
(define-read-only (get-regional-risk (region (string-ascii 64)))
    (map-get? regional-risks { region: region })
)

(define-read-only (get-trade-route-risk (route-id (string-ascii 64)))
    (map-get? trade-routes { route-id: route-id })
)

(define-read-only (get-risk-assessment (region (string-ascii 64)) (timestamp uint) (assessment-type uint))
    (map-get? risk-assessments { region: region, timestamp: timestamp, assessment-type: assessment-type })
)

(define-read-only (is-high-risk-region (region (string-ascii 64)))
    (match (map-get? regional-risks { region: region })
        region-data (>= (get overall-risk region-data) HIGH-RISK-THRESHOLD)
        false
    )
)

(define-read-only (is-critical-risk-region (region (string-ascii 64)))
    (match (map-get? regional-risks { region: region })
        region-data (>= (get overall-risk region-data) CRITICAL-RISK-THRESHOLD)
        false
    )
)

(define-read-only (get-global-risk-metrics)
    {
        total-regions: (var-get total-regions),
        high-risk-regions: (var-get high-risk-regions),
        critical-risk-regions: (var-get critical-risk-regions),
        global-risk-average: (var-get global-risk-average)
    }
)

(define-read-only (get-data-source-reliability (source (string-ascii 128)))
    (default-to u0 (map-get? trusted-data-sources source))
)
