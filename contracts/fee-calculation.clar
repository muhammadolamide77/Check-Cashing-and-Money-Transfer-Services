;; Fee Calculation Contract
;; Calculates transaction fees based on various parameters

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u400))
(define-constant ERR-INVALID-INPUT (err u401))
(define-constant ERR-FEE-STRUCTURE-NOT-FOUND (err u402))
(define-constant ERR-DISCOUNT-NOT-FOUND (err u403))

;; Data Variables
(define-data-var contract-active bool true)
(define-data-var base-check-fee uint u500000)
(define-data-var base-transfer-fee uint u1000000)
(define-data-var fee-percentage uint u300)

;; Data Maps
(define-map fee-structures
  (string-ascii 20)
  {
    base-fee: uint,
    percentage-fee: uint,
    min-fee: uint,
    max-fee: uint,
    currency: (string-ascii 3)
  }
)

(define-map volume-discounts
  uint
  {
    min-volume: uint,
    max-volume: uint,
    discount-percentage: uint,
    discount-type: (string-ascii 20)
  }
)

(define-map customer-volumes
  {customer-id: uint, period: uint}
  {
    total-amount: uint,
    transaction-count: uint,
    fee-total: uint
  }
)

(define-map special-rates
  {customer-id: uint, service-type: (string-ascii 20)}
  {
    custom-fee: uint,
    custom-percentage: uint,
    valid-until: uint,
    created-by: principal
  }
)

;; Authorization Functions
(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-authorized-manager)
  (or (is-contract-owner) (is-eq tx-sender CONTRACT-OWNER))
)

;; Validation Functions
(define-private (is-valid-amount (amount uint))
  (and (> amount u0) (< amount u1000000000))
)

(define-private (is-valid-percentage (percentage uint))
  (and (>= percentage u0) (<= percentage u10000))
)

(define-private (is-valid-service-type (service-type (string-ascii 20)))
  (or
    (is-eq service-type "check-cash")
    (is-eq service-type "money-transfer")
    (is-eq service-type "currency-exchange")
  )
)

(define-private (is-contract-active)
  (var-get contract-active)
)

;; Helper Functions
(define-private (get-current-period)
  (/ block-height u1008)
)

(define-private (calculate-percentage-fee (amount uint) (percentage uint))
  (/ (* amount percentage) u10000)
)

(define-private (get-customer-volume (customer-id uint))
  (let (
    (current-period (get-current-period))
  )
    (default-to
      {total-amount: u0, transaction-count: u0, fee-total: u0}
      (map-get? customer-volumes {customer-id: customer-id, period: current-period})
    )
  )
)

(define-private (update-customer-volume (customer-id uint) (amount uint) (fee uint))
  (let (
    (current-period (get-current-period))
    (current-volume (get-customer-volume customer-id))
  )
    (map-set customer-volumes
      {customer-id: customer-id, period: current-period}
      {
        total-amount: (+ (get total-amount current-volume) amount),
        transaction-count: (+ (get transaction-count current-volume) u1),
        fee-total: (+ (get fee-total current-volume) fee)
      }
    )
  )
)

(define-private (find-applicable-discount (volume uint))
  (let (
    (discount-1 (map-get? volume-discounts u1))
    (discount-2 (map-get? volume-discounts u2))
    (discount-3 (map-get? volume-discounts u3))
  )
    (if (and (is-some discount-3)
             (>= volume (get min-volume (unwrap-panic discount-3))))
      discount-3
      (if (and (is-some discount-2)
               (>= volume (get min-volume (unwrap-panic discount-2))))
        discount-2
        (if (and (is-some discount-1)
                 (>= volume (get min-volume (unwrap-panic discount-1))))
          discount-1
          none
        )
      )
    )
  )
)

;; Core Functions

;; Calculate check cashing fee
(define-public (calculate-check-fee (customer-id uint) (amount uint) (currency (string-ascii 3)))
  (let (
    (fee-structure (default-to
      {base-fee: (var-get base-check-fee), percentage-fee: (var-get fee-percentage), min-fee: u100000, max-fee: u10000000, currency: "USD"}
      (map-get? fee-structures "check-cash")))
    (base-fee (get base-fee fee-structure))
    (percentage-fee (calculate-percentage-fee amount (get percentage-fee fee-structure)))
    (total-fee (+ base-fee percentage-fee))
    (min-fee (get min-fee fee-structure))
    (max-fee (get max-fee fee-structure))
    (customer-volume (get-customer-volume customer-id))
    (applicable-discount (find-applicable-discount (get total-amount customer-volume)))
  )
    (asserts! (is-contract-active) ERR-NOT-AUTHORIZED)
    (asserts! (is-valid-amount amount) ERR-INVALID-INPUT)

    (let (
      (capped-fee (if (< total-fee min-fee) min-fee (if (> total-fee max-fee) max-fee total-fee)))
      (discounted-fee (match applicable-discount
        discount (- capped-fee (/ (* capped-fee (get discount-percentage discount)) u10000))
        capped-fee
      ))
    )
      (update-customer-volume customer-id amount discounted-fee)
      (ok discounted-fee)
    )
  )
)

;; Calculate money transfer fee
(define-public (calculate-transfer-fee (customer-id uint) (amount uint) (from-currency (string-ascii 3)) (to-currency (string-ascii 3)))
  (let (
    (fee-structure (default-to
      {base-fee: (var-get base-transfer-fee), percentage-fee: (var-get fee-percentage), min-fee: u200000, max-fee: u50000000, currency: "USD"}
      (map-get? fee-structures "money-transfer")))
    (base-fee (get base-fee fee-structure))
    (percentage-fee (calculate-percentage-fee amount (get percentage-fee fee-structure)))
    (currency-multiplier (if (is-eq from-currency to-currency) u100 u150))
    (total-fee (/ (* (+ base-fee percentage-fee) currency-multiplier) u100))
    (min-fee (get min-fee fee-structure))
    (max-fee (get max-fee fee-structure))
    (customer-volume (get-customer-volume customer-id))
    (applicable-discount (find-applicable-discount (get total-amount customer-volume)))
  )
    (asserts! (is-contract-active) ERR-NOT-AUTHORIZED)
    (asserts! (is-valid-amount amount) ERR-INVALID-INPUT)

    (let (
      (capped-fee (if (< total-fee min-fee) min-fee (if (> total-fee max-fee) max-fee total-fee)))
      (discounted-fee (match applicable-discount
        discount (- capped-fee (/ (* capped-fee (get discount-percentage discount)) u10000))
        capped-fee
      ))
    )
      (update-customer-volume customer-id amount discounted-fee)
      (ok discounted-fee)
    )
  )
)

;; Set fee structure
(define-public (set-fee-structure (service-type (string-ascii 20)) (base-fee uint) (percentage-fee uint) (min-fee uint) (max-fee uint) (currency (string-ascii 3)))
  (begin
    (asserts! (is-authorized-manager) ERR-NOT-AUTHORIZED)
    (asserts! (is-valid-service-type service-type) ERR-INVALID-INPUT)
    (asserts! (is-valid-percentage percentage-fee) ERR-INVALID-INPUT)
    (asserts! (<= min-fee max-fee) ERR-INVALID-INPUT)

    (map-set fee-structures service-type {
      base-fee: base-fee,
      percentage-fee: percentage-fee,
      min-fee: min-fee,
      max-fee: max-fee,
      currency: currency
    })

    (ok true)
  )
)

;; Set volume discount
(define-public (set-volume-discount (tier uint) (min-volume uint) (max-volume uint) (discount-percentage uint) (discount-type (string-ascii 20)))
  (begin
    (asserts! (is-authorized-manager) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= tier u1) (<= tier u5)) ERR-INVALID-INPUT)
    (asserts! (< min-volume max-volume) ERR-INVALID-INPUT)
    (asserts! (is-valid-percentage discount-percentage) ERR-INVALID-INPUT)

    (map-set volume-discounts tier {
      min-volume: min-volume,
      max-volume: max-volume,
      discount-percentage: discount-percentage,
      discount-type: discount-type
    })

    (ok true)
  )
)

;; Set special customer rate
(define-public (set-special-rate (customer-id uint) (service-type (string-ascii 20)) (custom-fee uint) (custom-percentage uint) (valid-blocks uint))
  (begin
    (asserts! (is-authorized-manager) ERR-NOT-AUTHORIZED)
    (asserts! (is-valid-service-type service-type) ERR-INVALID-INPUT)
    (asserts! (is-valid-percentage custom-percentage) ERR-INVALID-INPUT)

    (map-set special-rates
      {customer-id: customer-id, service-type: service-type}
      {
        custom-fee: custom-fee,
        custom-percentage: custom-percentage,
        valid-until: (+ block-height valid-blocks),
        created-by: tx-sender
      }
    )

    (ok true)
  )
)

;; Read-only Functions

;; Get fee structure
(define-read-only (get-fee-structure (service-type (string-ascii 20)))
  (map-get? fee-structures service-type)
)

;; Get volume discount
(define-read-only (get-volume-discount (tier uint))
  (map-get? volume-discounts tier)
)

;; Get customer volume
(define-read-only (get-customer-volume-info (customer-id uint))
  (get-customer-volume customer-id)
)

;; Get special rate
(define-read-only (get-special-rate (customer-id uint) (service-type (string-ascii 20)))
  (map-get? special-rates {customer-id: customer-id, service-type: service-type})
)

;; Preview fee calculation
(define-read-only (preview-check-fee (amount uint))
  (let (
    (fee-structure (default-to
      {base-fee: (var-get base-check-fee), percentage-fee: (var-get fee-percentage), min-fee: u100000, max-fee: u10000000, currency: "USD"}
      (map-get? fee-structures "check-cash")))
    (base-fee (get base-fee fee-structure))
    (percentage-fee (calculate-percentage-fee amount (get percentage-fee fee-structure)))
    (total-fee (+ base-fee percentage-fee))
    (min-fee (get min-fee fee-structure))
    (max-fee (get max-fee fee-structure))
  )
    (if (< total-fee min-fee) min-fee (if (> total-fee max-fee) max-fee total-fee))
  )
)

;; Administrative Functions

;; Set base fees
(define-public (set-base-fees (check-fee uint) (transfer-fee uint) (percentage uint))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-valid-percentage percentage) ERR-INVALID-INPUT)

    (var-set base-check-fee check-fee)
    (var-set base-transfer-fee transfer-fee)
    (var-set fee-percentage percentage)
    (ok true)
  )
)

;; Toggle contract active status
(define-public (toggle-contract-status)
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (var-set contract-active (not (var-get contract-active)))
    (ok (var-get contract-active))
  )
)

;; Get contract configuration
(define-read-only (get-contract-config)
  {
    active: (var-get contract-active),
    base-check-fee: (var-get base-check-fee),
    base-transfer-fee: (var-get base-transfer-fee),
    fee-percentage: (var-get fee-percentage)
  }
)
