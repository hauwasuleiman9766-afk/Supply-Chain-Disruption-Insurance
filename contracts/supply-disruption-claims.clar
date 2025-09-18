;; supply-disruption-claims
;; Automated payout processing for verified supply chain interruptions
;; Handles parametric insurance claims with instant settlement capabilities

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u300))
(define-constant ERR-INVALID-POLICY (err u301))
(define-constant ERR-POLICY-EXISTS (err u302))
(define-constant ERR-POLICY-NOT-FOUND (err u303))
(define-constant ERR-CLAIM-EXISTS (err u304))
(define-constant ERR-CLAIM-NOT-FOUND (err u305))
(define-constant ERR-INSUFFICIENT-FUNDS (err u306))
(define-constant ERR-POLICY-EXPIRED (err u307))
(define-constant ERR-CLAIM-ALREADY-SETTLED (err u308))
(define-constant ERR-INVALID-TRIGGER (err u309))
(define-constant ERR-PAYOUT-FAILED (err u310))

;; Contract constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MAX-PAYOUT-PERCENTAGE u100)
(define-constant MIN-DELAY-HOURS u24) ;; 24 hours minimum for claim
(define-constant MAX-CLAIM-WINDOW u604800) ;; 7 days to file claim (seconds)
(define-constant POLICY-FEE-PERCENTAGE u5) ;; 5% fee on premium

;; Policy status constants
(define-constant POLICY-ACTIVE u0)
(define-constant POLICY-SUSPENDED u1)
(define-constant POLICY-EXPIRED u2)
(define-constant POLICY-CANCELLED u3)

;; Claim status constants
(define-constant CLAIM-PENDING u0)
(define-constant CLAIM-APPROVED u1)
(define-constant CLAIM-REJECTED u2)
(define-constant CLAIM-SETTLED u3)

;; Trigger type constants
(define-constant TRIGGER-DELAY u0)
(define-constant TRIGGER-GEOPOLITICAL u1)
(define-constant TRIGGER-COMBINED u2)

;; Insurance policies
(define-map insurance-policies
    { policy-id: (string-ascii 64) }
    {
        policyholder: principal,
        insured-value: uint,
        premium-paid: uint,
        coverage-start: uint,
        coverage-end: uint,
        policy-status: uint,
        shipment-id: (string-ascii 64),
        region: (string-ascii 64),
        delay-threshold: uint, ;; Hours
        risk-threshold: uint,  ;; Risk level 0-100
        max-payout: uint,
        created-at: uint
    }
)

;; Claims records
(define-map claims
    { claim-id: (string-ascii 64) }
    {
        policy-id: (string-ascii 64),
        claimant: principal,
        claim-amount: uint,
        trigger-type: uint,
        trigger-data: {
            delay-hours: uint,
            risk-level: uint,
            verification-source: principal
        },
        claim-status: uint,
        filed-at: uint,
        processed-at: (optional uint),
        settled-at: (optional uint),
        payout-amount: uint,
        rejection-reason: (optional (string-ascii 256))
    }
)

;; Claim triggers - external data integration points
(define-map verified-delays
    { shipment-id: (string-ascii 64) }
    {
        delay-hours: uint,
        verified-by: principal,
        verified-at: uint,
        confidence-level: uint
    }
)

(define-map verified-risks
    { region: (string-ascii 64) }
    {
        risk-level: uint,
        verified-by: principal,
        verified-at: uint,
        risk-factors: (list 5 (string-ascii 256))
    }
)

;; Authorized verifiers and assessors
(define-map authorized-verifiers principal bool)
(define-map authorized-assessors principal bool)

;; Financial tracking
(define-data-var total-premiums uint u0)
(define-data-var total-claims uint u0)
(define-data-var total-payouts uint u0)
(define-data-var reserve-fund uint u0)

;; Events for claims processing
(define-private (log-policy-created (policy-id (string-ascii 64)) (policyholder principal) (insured-value uint))
    (print { event: "policy-created", policy-id: policy-id, policyholder: policyholder, insured-value: insured-value })
)

(define-private (log-claim-filed (claim-id (string-ascii 64)) (policy-id (string-ascii 64)) (claimant principal))
    (print { event: "claim-filed", claim-id: claim-id, policy-id: policy-id, claimant: claimant })
)

(define-private (log-claim-settled (claim-id (string-ascii 64)) (payout-amount uint) (claimant principal))
    (print { event: "claim-settled", claim-id: claim-id, payout-amount: payout-amount, claimant: claimant })
)

(define-private (log-automatic-payout (policy-id (string-ascii 64)) (trigger-type uint) (payout uint))
    (print { event: "automatic-payout", policy-id: policy-id, trigger-type: trigger-type, payout: payout })
)

;; Authorization functions
(define-public (authorize-verifier (verifier principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (map-set authorized-verifiers verifier true)
        (ok true)
    )
)

(define-public (authorize-assessor (assessor principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (map-set authorized-assessors assessor true)
        (ok true)
    )
)

(define-public (revoke-verifier (verifier principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (map-delete authorized-verifiers verifier)
        (ok true)
    )
)

;; Helper functions
(define-private (is-authorized-verifier (verifier principal))
    (default-to false (map-get? authorized-verifiers verifier))
)

(define-private (is-authorized-assessor (assessor principal))
    (default-to false (map-get? authorized-assessors assessor))
)

(define-private (calculate-premium (insured-value uint) (risk-level uint))
    ;; Risk-based premium calculation: base rate + risk multiplier
    (let (
        (base-rate u5) ;; 5% base rate
        (risk-multiplier (/ risk-level u10)) ;; Risk level affects premium
    )
        (/ (* insured-value (+ base-rate risk-multiplier)) u100)
    )
)

(define-private (calculate-payout (insured-value uint) (delay-hours uint) (risk-level uint) (trigger-type uint))
    (let (
        (delay-factor (if (>= delay-hours u72) u100 ;; Full payout for 3+ days
                         (if (>= delay-hours u48) u75  ;; 75% for 2+ days
                             (if (>= delay-hours u24) u50 u0)))) ;; 50% for 1+ day
        (risk-factor (if (>= risk-level u85) u100 ;; Full payout for critical risk
                        (if (>= risk-level u70) u75  ;; 75% for high risk
                            (if (>= risk-level u50) u50 u25)))) ;; Partial for medium risk
        (combined-factor (if (is-eq trigger-type TRIGGER-COMBINED)
                           (/ (+ delay-factor risk-factor) u2) ;; Average of both factors
                           (if (is-eq trigger-type TRIGGER-DELAY)
                               delay-factor
                               risk-factor)))
    )
        (/ (* insured-value combined-factor) u100)
    )
)

;; Main policy functions
(define-public (create-policy
    (policy-id (string-ascii 64))
    (insured-value uint)
    (coverage-duration uint) ;; in seconds
    (shipment-id (string-ascii 64))
    (region (string-ascii 64))
    (delay-threshold uint)
    (risk-threshold uint)
)
    (let (
        (current-time burn-block-height)
        (coverage-end (+ current-time coverage-duration))
        (premium (calculate-premium insured-value risk-threshold))
        (max-payout insured-value)
    )
        (asserts! (is-none (map-get? insurance-policies { policy-id: policy-id })) ERR-POLICY-EXISTS)
        (asserts! (> insured-value u0) ERR-INVALID-POLICY)
        (asserts! (>= delay-threshold MIN-DELAY-HOURS) ERR-INVALID-POLICY)
        (asserts! (<= risk-threshold u100) ERR-INVALID-POLICY)
        
        ;; Create policy record
        (map-set insurance-policies
            { policy-id: policy-id }
            {
                policyholder: tx-sender,
                insured-value: insured-value,
                premium-paid: premium,
                coverage-start: current-time,
                coverage-end: coverage-end,
                policy-status: POLICY-ACTIVE,
                shipment-id: shipment-id,
                region: region,
                delay-threshold: delay-threshold,
                risk-threshold: risk-threshold,
                max-payout: max-payout,
                created-at: current-time
            }
        )
        
        ;; Update financial tracking
        (var-set total-premiums (+ (var-get total-premiums) premium))
        (var-set reserve-fund (+ (var-get reserve-fund) premium))
        
        ;; Log policy creation
        (log-policy-created policy-id tx-sender insured-value)
        
        (ok policy-id)
    )
)

(define-public (file-claim
    (claim-id (string-ascii 64))
    (policy-id (string-ascii 64))
    (claim-amount uint)
    (trigger-type uint)
)
    (let (
        (policy (unwrap! (map-get? insurance-policies { policy-id: policy-id }) ERR-POLICY-NOT-FOUND))
        (current-time burn-block-height)
        (delay-data (map-get? verified-delays { shipment-id: (get shipment-id policy) }))
        (risk-data (map-get? verified-risks { region: (get region policy) }))
    )
        (asserts! (is-eq tx-sender (get policyholder policy)) ERR-NOT-AUTHORIZED)
        (asserts! (is-none (map-get? claims { claim-id: claim-id })) ERR-CLAIM-EXISTS)
        (asserts! (is-eq (get policy-status policy) POLICY-ACTIVE) ERR-POLICY-EXPIRED)
        (asserts! (< current-time (get coverage-end policy)) ERR-POLICY-EXPIRED)
        (asserts! (<= claim-amount (get max-payout policy)) ERR-INVALID-POLICY)
        (asserts! (<= trigger-type TRIGGER-COMBINED) ERR-INVALID-TRIGGER)
        
        ;; Verify trigger conditions based on type
        (let (
            (delay-hours (match delay-data
                data (get delay-hours data)
                u0
            ))
            (risk-level (match risk-data
                data (get risk-level data)
                u0
            ))
            (verification-source (match delay-data
                data (get verified-by data)
                (match risk-data
                    risk-info (get verified-by risk-info)
                    tx-sender
                )
            ))
        )
            ;; Check if triggers meet policy thresholds
            (asserts! 
                (or 
                    (and (is-eq trigger-type TRIGGER-DELAY) (>= delay-hours (get delay-threshold policy)))
                    (and (is-eq trigger-type TRIGGER-GEOPOLITICAL) (>= risk-level (get risk-threshold policy)))
                    (and (is-eq trigger-type TRIGGER-COMBINED) 
                         (>= delay-hours (get delay-threshold policy))
                         (>= risk-level (get risk-threshold policy)))
                ) 
                ERR-INVALID-TRIGGER
            )
            
            ;; Create claim record
            (map-set claims
                { claim-id: claim-id }
                {
                    policy-id: policy-id,
                    claimant: tx-sender,
                    claim-amount: claim-amount,
                    trigger-type: trigger-type,
                    trigger-data: {
                        delay-hours: delay-hours,
                        risk-level: risk-level,
                        verification-source: verification-source
                    },
                    claim-status: CLAIM-PENDING,
                    filed-at: current-time,
                    processed-at: none,
                    settled-at: none,
                    payout-amount: u0,
                    rejection-reason: none
                }
            )
            
            ;; Update claim statistics
            (var-set total-claims (+ (var-get total-claims) u1))
            
            ;; Log claim filing
            (log-claim-filed claim-id policy-id tx-sender)
            
            (ok claim-id)
        )
    )
)

(define-public (process-automatic-payout
    (policy-id (string-ascii 64))
    (trigger-type uint)
)
    (let (
        (policy (unwrap! (map-get? insurance-policies { policy-id: policy-id }) ERR-POLICY-NOT-FOUND))
        (current-time burn-block-height)
        (delay-data (map-get? verified-delays { shipment-id: (get shipment-id policy) }))
        (risk-data (map-get? verified-risks { region: (get region policy) }))
    )
        (asserts! (is-authorized-verifier tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get policy-status policy) POLICY-ACTIVE) ERR-POLICY-EXPIRED)
        
        (let (
            (delay-hours (match delay-data
                data (get delay-hours data)
                u0
            ))
            (risk-level (match risk-data
                data (get risk-level data)
                u0
            ))
            (payout-amount (calculate-payout 
                (get insured-value policy) 
                delay-hours 
                risk-level 
                trigger-type
            ))
        )
            ;; Verify sufficient funds and trigger conditions
            (asserts! (<= payout-amount (var-get reserve-fund)) ERR-INSUFFICIENT-FUNDS)
            (asserts! (> payout-amount u0) ERR-INVALID-TRIGGER)
            
            ;; Process payout
            (var-set reserve-fund (- (var-get reserve-fund) payout-amount))
            (var-set total-payouts (+ (var-get total-payouts) payout-amount))
            
            ;; Update policy status
            (map-set insurance-policies
                { policy-id: policy-id }
                (merge policy { policy-status: POLICY-EXPIRED })
            )
            
            ;; Log automatic payout
            (log-automatic-payout policy-id trigger-type payout-amount)
            
            (ok payout-amount)
        )
    )
)

;; External data verification functions
(define-public (verify-shipment-delay
    (shipment-id (string-ascii 64))
    (delay-hours uint)
    (confidence-level uint)
)
    (let (
        (current-time burn-block-height)
    )
        (asserts! (is-authorized-verifier tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (>= confidence-level u70) ERR-INVALID-TRIGGER) ;; Minimum 70% confidence
        
        (map-set verified-delays
            { shipment-id: shipment-id }
            {
                delay-hours: delay-hours,
                verified-by: tx-sender,
                verified-at: current-time,
                confidence-level: confidence-level
            }
        )
        
        (ok true)
    )
)

(define-public (verify-regional-risk
    (region (string-ascii 64))
    (risk-level uint)
    (risk-factors (list 5 (string-ascii 256)))
)
    (let (
        (current-time burn-block-height)
    )
        (asserts! (is-authorized-assessor tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (<= risk-level u100) ERR-INVALID-TRIGGER)
        
        (map-set verified-risks
            { region: region }
            {
                risk-level: risk-level,
                verified-by: tx-sender,
                verified-at: current-time,
                risk-factors: risk-factors
            }
        )
        
        (ok true)
    )
)

;; Query functions
(define-read-only (get-policy (policy-id (string-ascii 64)))
    (map-get? insurance-policies { policy-id: policy-id })
)

(define-read-only (get-claim (claim-id (string-ascii 64)))
    (map-get? claims { claim-id: claim-id })
)

(define-read-only (get-verified-delay (shipment-id (string-ascii 64)))
    (map-get? verified-delays { shipment-id: shipment-id })
)

(define-read-only (get-verified-risk (region (string-ascii 64)))
    (map-get? verified-risks { region: region })
)

(define-read-only (is-policy-active (policy-id (string-ascii 64)))
    (match (map-get? insurance-policies { policy-id: policy-id })
        policy (is-eq (get policy-status policy) POLICY-ACTIVE)
        false
    )
)

(define-read-only (get-financial-metrics)
    {
        total-premiums: (var-get total-premiums),
        total-claims: (var-get total-claims),
        total-payouts: (var-get total-payouts),
        reserve-fund: (var-get reserve-fund),
        claims-ratio: (if (> (var-get total-premiums) u0)
                        (/ (* (var-get total-payouts) u100) (var-get total-premiums))
                        u0)
    }
)

(define-read-only (estimate-payout 
    (insured-value uint) 
    (delay-hours uint) 
    (risk-level uint) 
    (trigger-type uint)
)
    (calculate-payout insured-value delay-hours risk-level trigger-type)
)
