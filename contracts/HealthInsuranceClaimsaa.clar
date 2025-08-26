;; Health Insurance Claims Smart Contract
;; Automated insurance claim processing with fraud detection and instant settlements
;; Built on Stacks Blockchain using Clarity

;; Define constants for error handling
(define-constant contract-owner tx-sender)
(define-constant err-unauthorized (err u400))
(define-constant err-invalid-claim (err u401))
(define-constant err-insufficient-funds (err u402))
(define-constant err-claim-not-found (err u403))
(define-constant err-fraud-detected (err u404))
(define-constant err-already-processed (err u405))

;; Define data variables
(define-data-var claim-counter uint u0)
(define-data-var total-pool uint u1000000) ;; Initial pool of 1M microSTX
(define-data-var fraud-threshold uint u75) ;; Fraud risk threshold (75%)

;; Define data structures
(define-map claims 
  uint 
  {
    patient: principal,
    provider: principal,
    amount: uint,
    diagnosis-code: (string-ascii 10),
    service-date: uint,
    status: (string-ascii 20),
    fraud-score: uint,
    settlement-amount: uint,
    timestamp: uint
  })

(define-map user-claim-history 
  principal 
  {
    total-claims: uint,
    last-claim-date: uint,
    total-settled: uint
  })

;; Function 1: Submit and Process Insurance Claim with Fraud Detection
(define-public (submit-claim 
  (provider principal)
  (amount uint)
  (diagnosis-code (string-ascii 10))
  (service-date uint))
  (let 
    (
      (claim-id (+ (var-get claim-counter) u1))
      (patient tx-sender)
      (current-time stacks-block-height)
      (user-history (default-to {total-claims: u0, last-claim-date: u0, total-settled: u0} 
                                (map-get? user-claim-history patient)))
      (fraud-score (calculate-fraud-score patient amount service-date (get total-claims user-history) (get last-claim-date user-history)))
      (is-fraudulent (>= fraud-score (var-get fraud-threshold)))
      (status (if is-fraudulent "FRAUD_DETECTED" "APPROVED"))
      (settlement-amount (if is-fraudulent u0 (calculate-settlement amount fraud-score)))
    )
    
    ;; Validation checks
    (asserts! (> amount u0) err-invalid-claim)
    (asserts! (> service-date u0) err-invalid-claim)
    (asserts! (<= amount (var-get total-pool)) err-insufficient-funds)
    
    ;; Fraud detection: Reject if fraud detected
    (if is-fraudulent
      (begin
        ;; Record fraudulent claim
        (map-set claims claim-id {
          patient: patient,
          provider: provider,
          amount: amount,
          diagnosis-code: diagnosis-code,
          service-date: service-date,
          status: status,
          fraud-score: fraud-score,
          settlement-amount: u0,
          timestamp: current-time
        })
        (var-set claim-counter claim-id)
        err-fraud-detected
      )
      (begin
        ;; Process legitimate claim with instant settlement
        (map-set claims claim-id {
          patient: patient,
          provider: provider,
          amount: amount,
          diagnosis-code: diagnosis-code,
          service-date: service-date,
          status: status,
          fraud-score: fraud-score,
          settlement-amount: settlement-amount,
          timestamp: current-time
        })
        
        ;; Update user history
        (map-set user-claim-history patient {
          total-claims: (+ (get total-claims user-history) u1),
          last-claim-date: current-time,
          total-settled: (+ (get total-settled user-history) settlement-amount)
        })
        
        ;; Update pool balance and counter
        (var-set total-pool (- (var-get total-pool) settlement-amount))
        (var-set claim-counter claim-id)
        
        ;; Instant settlement via STX transfer
        (if (> settlement-amount u0)
          (try! (as-contract (stx-transfer? settlement-amount tx-sender patient)))
          true
        )
        
        (ok {claim-id: claim-id, status: status, settlement-amount: settlement-amount, fraud-score: fraud-score})
      )
    )
  ))

;; Function 2: Get Claim Details and Settlement Information
(define-read-only (get-claim-details (claim-id uint))
  (let 
    (
      (claim-data (map-get? claims claim-id))
    )
    (match claim-data
      claim-info 
      (ok {
        claim-id: claim-id,
        patient: (get patient claim-info),
        provider: (get provider claim-info),
        amount: (get amount claim-info),
        diagnosis-code: (get diagnosis-code claim-info),
        service-date: (get service-date claim-info),
        status: (get status claim-info),
        fraud-score: (get fraud-score claim-info),
        settlement-amount: (get settlement-amount claim-info),
        processing-time: (- stacks-block-height (get timestamp claim-info)),
        timestamp: (get timestamp claim-info)
      })
      err-claim-not-found
    )
  ))

;; Helper function: Calculate fraud risk score (0-100)
(define-private (calculate-fraud-score 
  (patient principal)
  (amount uint)
  (service-date uint)
  (total-previous-claims uint)
  (last-claim-date uint))
  (let 
    (
      (amount-risk (if (> amount u50000) u30 (if (> amount u10000) u15 u0))) ;; High amount risk
      (frequency-risk (if (> total-previous-claims u5) u25 (if (> total-previous-claims u2) u10 u0))) ;; Frequent claims risk
      (timing-risk (if (and (> last-claim-date u0) (< (- stacks-block-height last-claim-date) u144)) u20 u0)) ;; Recent claim risk (~1 day)
      (weekend-risk (if (is-eq (mod service-date u7) u0) u10 u0)) ;; Weekend service risk
    )
    (+ amount-risk frequency-risk timing-risk weekend-risk)
  ))

;; Helper function: Calculate settlement amount based on coverage and fraud score
(define-private (calculate-settlement (claim-amount uint) (fraud-score uint))
  (let 
    (
      (base-coverage u80) ;; 80% coverage
      (fraud-penalty (if (> fraud-score u50) u10 u0)) ;; 10% penalty for medium fraud risk
      (final-coverage (- base-coverage fraud-penalty))
    )
    (/ (* claim-amount final-coverage) u100)
  ))

;; Read-only functions for contract state
(define-read-only (get-total-pool)
  (ok (var-get total-pool)))

(define-read-only (get-claim-counter)
  (ok (var-get claim-counter)))

(define-read-only (get-user-history (user principal))
  (ok (map-get? user-claim-history user)))

(define-read-only (get-fraud-threshold)
  (ok (var-get fraud-threshold)))

;; Owner-only function to adjust fraud threshold
(define-public (set-fraud-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
    (asserts! (<= new-threshold u100) err-invalid-claim)
    (var-set fraud-threshold new-threshold)
    (ok true)
  ))

;; Owner-only function to add funds to insurance pool
(define-public (add-to-pool (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
    (asserts! (> amount u0) err-invalid-claim)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set total-pool (+ (var-get total-pool) amount))
    (ok true)
  ))