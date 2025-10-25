;; Pricing Negotiation Executor Smart Contract
;; Manages pharmaceutical pricing, purchase agreements, delivery tracking, rebates, and invoicing

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-proposal-expired (err u105))
(define-constant err-already-accepted (err u106))
(define-constant err-agreement-inactive (err u107))
(define-constant err-insufficient-volume (err u108))
(define-constant err-invalid-rebate (err u109))

;; Data Variables
(define-data-var proposal-nonce uint u0)
(define-data-var agreement-nonce uint u0)
(define-data-var delivery-nonce uint u0)
(define-data-var invoice-nonce uint u0)

;; Data Maps

;; Pricing Proposals
(define-map proposals
  { proposal-id: uint }
  {
    manufacturer: principal,
    drug-id: (string-ascii 50),
    base-price: uint,
    volume-tier-threshold: uint,
    rebate-percentage: uint,
    expiration-height: uint,
    status: (string-ascii 20),
    created-at: uint
  }
)

;; Purchase Agreements
(define-map agreements
  { agreement-id: uint }
  {
    proposal-id: uint,
    healthcare-system: principal,
    agreed-price: uint,
    committed-volume: uint,
    rebate-terms: uint,
    status: (string-ascii 20),
    start-height: uint,
    duration-blocks: uint
  }
)

;; Delivery Records
(define-map deliveries
  { delivery-id: uint }
  {
    agreement-id: uint,
    quantity: uint,
    delivery-height: uint,
    verified: bool,
    verifier: (optional principal)
  }
)

;; Usage Metrics per Agreement
(define-map usage-metrics
  { agreement-id: uint }
  {
    total-delivered: uint,
    total-invoiced: uint,
    rebate-earned: uint,
    rebate-paid: uint,
    last-updated: uint
  }
)

;; Invoices
(define-map invoices
  { invoice-id: uint }
  {
    agreement-id: uint,
    quantity: uint,
    base-amount: uint,
    rebate-amount: uint,
    net-amount: uint,
    status: (string-ascii 20),
    created-at: uint,
    paid-at: (optional uint)
  }
)

;; Manufacturer profiles
(define-map manufacturers
  { manufacturer: principal }
  {
    active-proposals: uint,
    total-agreements: uint,
    total-volume: uint,
    is-verified: bool
  }
)

;; Healthcare system profiles
(define-map healthcare-systems
  { system: principal }
  {
    active-agreements: uint,
    total-volume-purchased: uint,
    total-rebates-received: uint,
    is-verified: bool
  }
)

;; Read-only functions

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals { proposal-id: proposal-id })
)

(define-read-only (get-agreement (agreement-id uint))
  (map-get? agreements { agreement-id: agreement-id })
)

(define-read-only (get-delivery (delivery-id uint))
  (map-get? deliveries { delivery-id: delivery-id })
)

(define-read-only (get-usage-metrics (agreement-id uint))
  (map-get? usage-metrics { agreement-id: agreement-id })
)

(define-read-only (get-invoice (invoice-id uint))
  (map-get? invoices { invoice-id: invoice-id })
)

(define-read-only (get-manufacturer-profile (manufacturer principal))
  (map-get? manufacturers { manufacturer: manufacturer })
)

(define-read-only (get-healthcare-system-profile (system principal))
  (map-get? healthcare-systems { system: system })
)

(define-read-only (get-proposal-count)
  (var-get proposal-nonce)
)

(define-read-only (get-agreement-count)
  (var-get agreement-nonce)
)

(define-read-only (calculate-rebate (base-amount uint) (rebate-percentage uint))
  (/ (* base-amount rebate-percentage) u100)
)

(define-read-only (is-proposal-expired (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    proposal (ok (>= block-height (get expiration-height proposal)))
    err-not-found
  )
)

;; Private functions

(define-private (initialize-manufacturer (manufacturer principal))
  (match (map-get? manufacturers { manufacturer: manufacturer })
    profile true
    (begin
      (map-set manufacturers
        { manufacturer: manufacturer }
        {
          active-proposals: u0,
          total-agreements: u0,
          total-volume: u0,
          is-verified: false
        }
      )
      true
    )
  )
)

(define-private (initialize-healthcare-system (system principal))
  (match (map-get? healthcare-systems { system: system })
    profile true
    (begin
      (map-set healthcare-systems
        { system: system }
        {
          active-agreements: u0,
          total-volume-purchased: u0,
          total-rebates-received: u0,
          is-verified: false
        }
      )
      true
    )
  )
)

(define-private (initialize-usage-metrics (agreement-id uint))
  (map-set usage-metrics
    { agreement-id: agreement-id }
    {
      total-delivered: u0,
      total-invoiced: u0,
      rebate-earned: u0,
      rebate-paid: u0,
      last-updated: block-height
    }
  )
)

;; Public functions

;; Create a pricing proposal
(define-public (create-proposal
    (drug-id (string-ascii 50))
    (base-price uint)
    (volume-tier-threshold uint)
    (rebate-percentage uint)
    (duration-blocks uint)
  )
  (let
    (
      (proposal-id (+ (var-get proposal-nonce) u1))
      (manufacturer tx-sender)
    )
    (asserts! (> base-price u0) err-invalid-amount)
    (asserts! (<= rebate-percentage u100) err-invalid-rebate)
    (asserts! (> duration-blocks u0) err-invalid-amount)
    
    (initialize-manufacturer manufacturer)
    
    (map-set proposals
      { proposal-id: proposal-id }
      {
        manufacturer: manufacturer,
        drug-id: drug-id,
        base-price: base-price,
        volume-tier-threshold: volume-tier-threshold,
        rebate-percentage: rebate-percentage,
        expiration-height: (+ block-height duration-blocks),
        status: "active",
        created-at: block-height
      }
    )
    
    ;; Update manufacturer profile
    (match (map-get? manufacturers { manufacturer: manufacturer })
      profile
        (map-set manufacturers
          { manufacturer: manufacturer }
          (merge profile { active-proposals: (+ (get active-proposals profile) u1) })
        )
      false
    )
    
    (var-set proposal-nonce proposal-id)
    (ok proposal-id)
  )
)

;; Update proposal status
(define-public (withdraw-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get manufacturer proposal)) err-unauthorized)
    (asserts! (is-eq (get status proposal) "active") err-invalid-status)
    
    (map-set proposals
      { proposal-id: proposal-id }
      (merge proposal { status: "withdrawn" })
    )
    (ok true)
  )
)

;; Healthcare system accepts a proposal
(define-public (accept-proposal (proposal-id uint) (committed-volume uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) err-not-found))
      (agreement-id (+ (var-get agreement-nonce) u1))
      (healthcare-system tx-sender)
    )
    (asserts! (is-eq (get status proposal) "active") err-invalid-status)
    (asserts! (< block-height (get expiration-height proposal)) err-proposal-expired)
    (asserts! (> committed-volume u0) err-invalid-amount)
    (asserts! (not (is-eq healthcare-system (get manufacturer proposal))) err-unauthorized)
    
    (initialize-healthcare-system healthcare-system)
    
    ;; Create agreement
    (map-set agreements
      { agreement-id: agreement-id }
      {
        proposal-id: proposal-id,
        healthcare-system: healthcare-system,
        agreed-price: (get base-price proposal),
        committed-volume: committed-volume,
        rebate-terms: (get rebate-percentage proposal),
        status: "active",
        start-height: block-height,
        duration-blocks: (- (get expiration-height proposal) block-height)
      }
    )
    
    ;; Initialize usage metrics
    (initialize-usage-metrics agreement-id)
    
    ;; Update profiles
    (match (map-get? manufacturers { manufacturer: (get manufacturer proposal) })
      mfr-profile
        (map-set manufacturers
          { manufacturer: (get manufacturer proposal) }
          (merge mfr-profile { total-agreements: (+ (get total-agreements mfr-profile) u1) })
        )
      false
    )
    
    (match (map-get? healthcare-systems { system: healthcare-system })
      sys-profile
        (map-set healthcare-systems
          { system: healthcare-system }
          (merge sys-profile { active-agreements: (+ (get active-agreements sys-profile) u1) })
        )
      false
    )
    
    (var-set agreement-nonce agreement-id)
    (ok agreement-id)
  )
)

;; Record a delivery
(define-public (record-delivery (agreement-id uint) (quantity uint))
  (let
    (
      (agreement (unwrap! (map-get? agreements { agreement-id: agreement-id }) err-not-found))
      (proposal (unwrap! (map-get? proposals { proposal-id: (get proposal-id agreement) }) err-not-found))
      (delivery-id (+ (var-get delivery-nonce) u1))
      (metrics (unwrap! (map-get? usage-metrics { agreement-id: agreement-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get manufacturer proposal)) err-unauthorized)
    (asserts! (is-eq (get status agreement) "active") err-agreement-inactive)
    (asserts! (> quantity u0) err-invalid-amount)
    
    ;; Create delivery record
    (map-set deliveries
      { delivery-id: delivery-id }
      {
        agreement-id: agreement-id,
        quantity: quantity,
        delivery-height: block-height,
        verified: false,
        verifier: none
      }
    )
    
    ;; Update usage metrics
    (map-set usage-metrics
      { agreement-id: agreement-id }
      (merge metrics {
        total-delivered: (+ (get total-delivered metrics) quantity),
        last-updated: block-height
      })
    )
    
    (var-set delivery-nonce delivery-id)
    (ok delivery-id)
  )
)

;; Verify delivery
(define-public (verify-delivery (delivery-id uint))
  (let
    (
      (delivery (unwrap! (map-get? deliveries { delivery-id: delivery-id }) err-not-found))
      (agreement (unwrap! (map-get? agreements { agreement-id: (get agreement-id delivery) }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get healthcare-system agreement)) err-unauthorized)
    (asserts! (not (get verified delivery)) err-already-accepted)
    
    (map-set deliveries
      { delivery-id: delivery-id }
      (merge delivery {
        verified: true,
        verifier: (some tx-sender)
      })
    )
    (ok true)
  )
)

;; Generate invoice
(define-public (generate-invoice (agreement-id uint) (quantity uint))
  (let
    (
      (agreement (unwrap! (map-get? agreements { agreement-id: agreement-id }) err-not-found))
      (proposal (unwrap! (map-get? proposals { proposal-id: (get proposal-id agreement) }) err-not-found))
      (metrics (unwrap! (map-get? usage-metrics { agreement-id: agreement-id }) err-not-found))
      (invoice-id (+ (var-get invoice-nonce) u1))
      (base-amount (* (get agreed-price agreement) quantity))
      (is-rebate-eligible (>= (get total-delivered metrics) (get volume-tier-threshold proposal)))
      (rebate-amount (if is-rebate-eligible (calculate-rebate base-amount (get rebate-terms agreement)) u0))
      (net-amount (- base-amount rebate-amount))
    )
    (asserts! (is-eq tx-sender (get manufacturer proposal)) err-unauthorized)
    (asserts! (is-eq (get status agreement) "active") err-agreement-inactive)
    (asserts! (> quantity u0) err-invalid-amount)
    (asserts! (<= quantity (- (get total-delivered metrics) (get total-invoiced metrics))) err-insufficient-volume)
    
    ;; Create invoice
    (map-set invoices
      { invoice-id: invoice-id }
      {
        agreement-id: agreement-id,
        quantity: quantity,
        base-amount: base-amount,
        rebate-amount: rebate-amount,
        net-amount: net-amount,
        status: "pending",
        created-at: block-height,
        paid-at: none
      }
    )
    
    ;; Update metrics
    (map-set usage-metrics
      { agreement-id: agreement-id }
      (merge metrics {
        total-invoiced: (+ (get total-invoiced metrics) quantity),
        rebate-earned: (+ (get rebate-earned metrics) rebate-amount),
        last-updated: block-height
      })
    )
    
    (var-set invoice-nonce invoice-id)
    (ok invoice-id)
  )
)

;; Pay invoice
(define-public (pay-invoice (invoice-id uint))
  (let
    (
      (invoice (unwrap! (map-get? invoices { invoice-id: invoice-id }) err-not-found))
      (agreement (unwrap! (map-get? agreements { agreement-id: (get agreement-id invoice) }) err-not-found))
      (proposal (unwrap! (map-get? proposals { proposal-id: (get proposal-id agreement) }) err-not-found))
      (metrics (unwrap! (map-get? usage-metrics { agreement-id: (get agreement-id invoice) }) err-not-found))
      (healthcare-system (get healthcare-system agreement))
      (manufacturer (get manufacturer proposal))
    )
    (asserts! (is-eq tx-sender healthcare-system) err-unauthorized)
    (asserts! (is-eq (get status invoice) "pending") err-invalid-status)
    
    ;; Transfer payment
    (try! (stx-transfer? (get net-amount invoice) healthcare-system manufacturer))
    
    ;; Update invoice status
    (map-set invoices
      { invoice-id: invoice-id }
      (merge invoice {
        status: "paid",
        paid-at: (some block-height)
      })
    )
    
    ;; Update rebate paid in metrics
    (map-set usage-metrics
      { agreement-id: (get agreement-id invoice) }
      (merge metrics {
        rebate-paid: (+ (get rebate-paid metrics) (get rebate-amount invoice)),
        last-updated: block-height
      })
    )
    
    ;; Update healthcare system profile
    (match (map-get? healthcare-systems { system: healthcare-system })
      sys-profile
        (map-set healthcare-systems
          { system: healthcare-system }
          (merge sys-profile {
            total-volume-purchased: (+ (get total-volume-purchased sys-profile) (get quantity invoice)),
            total-rebates-received: (+ (get total-rebates-received sys-profile) (get rebate-amount invoice))
          })
        )
      false
    )
    
    (ok true)
  )
)

;; Terminate agreement
(define-public (terminate-agreement (agreement-id uint))
  (let
    (
      (agreement (unwrap! (map-get? agreements { agreement-id: agreement-id }) err-not-found))
      (proposal (unwrap! (map-get? proposals { proposal-id: (get proposal-id agreement) }) err-not-found))
    )
    (asserts! 
      (or 
        (is-eq tx-sender (get healthcare-system agreement))
        (is-eq tx-sender (get manufacturer proposal))
      )
      err-unauthorized
    )
    (asserts! (is-eq (get status agreement) "active") err-invalid-status)
    
    (map-set agreements
      { agreement-id: agreement-id }
      (merge agreement { status: "terminated" })
    )
    (ok true)
  )
)

;; Admin function to verify manufacturer
(define-public (verify-manufacturer (manufacturer principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (initialize-manufacturer manufacturer)
    (match (map-get? manufacturers { manufacturer: manufacturer })
      profile
        (begin
          (map-set manufacturers
            { manufacturer: manufacturer }
            (merge profile { is-verified: true })
          )
          (ok true)
        )
      err-not-found
    )
  )
)

;; Admin function to verify healthcare system
(define-public (verify-healthcare-system (system principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (initialize-healthcare-system system)
    (match (map-get? healthcare-systems { system: system })
      profile
        (begin
          (map-set healthcare-systems
            { system: system }
            (merge profile { is-verified: true })
          )
          (ok true)
        )
      err-not-found
    )
  )
)


;; title: pricing-negotiation-executor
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

