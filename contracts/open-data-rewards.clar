;; Tokenized Open Data Reward Program
;; A smart contract for incentivizing governments to share verified datasets via token rewards

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-invalid-provider (err u102))
(define-constant err-invalid-dataset (err u103))
(define-constant err-already-registered (err u104))
(define-constant err-insufficient-balance (err u105))
(define-constant err-invalid-validator (err u106))
(define-constant err-already-validated (err u107))
(define-constant err-not-validated (err u108))
(define-constant err-insufficient-stake (err u109))
(define-constant err-no-rewards (err u110))
(define-constant err-invalid-quality-score (err u111))
(define-constant err-dataset-not-approved (err u112))
(define-constant err-invalid-category (err u113))
(define-constant err-stake-locked (err u114))
(define-constant err-already-staked (err u115))

;; Data quality score thresholds
(define-constant min-quality-score u50)
(define-constant high-quality-threshold u80)
(define-constant excellent-quality-threshold u95)

;; Reward multipliers (in basis points, 100 = 1x)
(define-constant base-reward-amount u1000000)
(define-constant high-quality-multiplier u150)
(define-constant excellent-quality-multiplier u200)
(define-constant reputation-bonus-multiplier u120)

;; Staking parameters
(define-constant min-stake-amount u100000)
(define-constant stake-lock-period u144) ;; approximately 1 day in blocks

;; Data Variables
(define-data-var next-provider-id uint u1)
(define-data-var next-dataset-id uint u1)
(define-data-var next-validation-id uint u1)
(define-data-var total-reward-pool uint u100000000)
(define-data-var distributed-rewards uint u0)
(define-data-var required-validator-approvals uint u2)

;; Data Maps

;; Provider registry
(define-map providers
  { provider-id: uint }
  {
    wallet-address: principal,
    organization-name: (string-ascii 100),
    registration-block: uint,
    total-datasets: uint,
    approved-datasets: uint,
    reputation-score: uint,
    total-rewards-earned: uint,
    is-active: bool
  }
)

;; Provider lookup by address
(define-map provider-addresses
  { wallet-address: principal }
  { provider-id: uint }
)

;; Dataset registry
(define-map datasets
  { dataset-id: uint }
  {
    provider-id: uint,
    title: (string-ascii 200),
    category: (string-ascii 50),
    data-size-mb: uint,
    submission-block: uint,
    quality-score: uint,
    validation-count: uint,
    total-stake-amount: uint,
    is-validated: bool,
    is-approved: bool,
    reward-claimed: bool,
    reward-amount: uint
  }
)

;; Validator registry
(define-map validators
  { validator-address: principal }
  {
    registration-block: uint,
    total-validations: uint,
    is-active: bool
  }
)

;; Dataset validations
(define-map dataset-validations
  { dataset-id: uint, validator-address: principal }
  {
    validation-block: uint,
    quality-score: uint,
    approved: bool,
    comments: (string-ascii 500)
  }
)

;; Community stakes on datasets
(define-map dataset-stakes
  { dataset-id: uint, staker-address: principal }
  {
    stake-amount: uint,
    stake-block: uint,
    unlock-block: uint,
    rewards-earned: uint,
    is-active: bool
  }
)

;; Category multipliers for high-demand data types
(define-map category-multipliers
  { category: (string-ascii 50) }
  { multiplier: uint }
)

;; Provider pending rewards
(define-map provider-rewards
  { provider-id: uint }
  { pending-amount: uint }
)

;; Read-only functions

(define-read-only (get-provider (provider-id uint))
  (map-get? providers { provider-id: provider-id })
)

(define-read-only (get-provider-by-address (wallet-address principal))
  (match (map-get? provider-addresses { wallet-address: wallet-address })
    provider-data (map-get? providers { provider-id: (get provider-id provider-data) })
    none
  )
)

(define-read-only (get-dataset (dataset-id uint))
  (map-get? datasets { dataset-id: dataset-id })
)

(define-read-only (is-validator (validator-address principal))
  (match (map-get? validators { validator-address: validator-address })
    validator-data (get is-active validator-data)
    false
  )
)

(define-read-only (get-validator-info (validator-address principal))
  (map-get? validators { validator-address: validator-address })
)

(define-read-only (get-dataset-validation (dataset-id uint) (validator-address principal))
  (map-get? dataset-validations { dataset-id: dataset-id, validator-address: validator-address })
)

(define-read-only (get-stake-info (dataset-id uint) (staker-address principal))
  (map-get? dataset-stakes { dataset-id: dataset-id, staker-address: staker-address })
)

(define-read-only (get-category-multiplier (category (string-ascii 50)))
  (default-to { multiplier: u100 } (map-get? category-multipliers { category: category }))
)

(define-read-only (get-pending-rewards (provider-id uint))
  (default-to { pending-amount: u0 } (map-get? provider-rewards { provider-id: provider-id }))
)

(define-read-only (get-reward-pool-status)
  {
    total-pool: (var-get total-reward-pool),
    distributed: (var-get distributed-rewards),
    remaining: (- (var-get total-reward-pool) (var-get distributed-rewards))
  }
)

(define-read-only (get-contract-stats)
  {
    total-providers: (- (var-get next-provider-id) u1),
    total-datasets: (- (var-get next-dataset-id) u1),
    total-validations: (- (var-get next-validation-id) u1),
    reward-pool-remaining: (- (var-get total-reward-pool) (var-get distributed-rewards))
  }
)

;; Private functions

(define-private (calculate-reward-amount (quality-score uint) (category (string-ascii 50)) (reputation-score uint))
  (let
    (
      (base-amount base-reward-amount)
      (quality-multiplier
        (if (>= quality-score excellent-quality-threshold)
          excellent-quality-multiplier
          (if (>= quality-score high-quality-threshold)
            high-quality-multiplier
            u100
          )
        )
      )
      (category-mult (get multiplier (get-category-multiplier category)))
      (reputation-mult (if (>= reputation-score u80) reputation-bonus-multiplier u100))
    )
    (/ (* (* (* base-amount quality-multiplier) category-mult) reputation-mult) u1000000)
  )
)

(define-private (update-provider-reputation (provider-id uint) (quality-score uint))
  (match (map-get? providers { provider-id: provider-id })
    provider-data
      (let
        (
          (current-reputation (get reputation-score provider-data))
          (approved-count (get approved-datasets provider-data))
          (new-reputation (/ (+ (* current-reputation approved-count) quality-score) (+ approved-count u1)))
        )
        (map-set providers
          { provider-id: provider-id }
          (merge provider-data { reputation-score: new-reputation })
        )
        (ok new-reputation)
      )
    (err err-invalid-provider)
  )
)

;; Public functions

;; Admin functions

(define-public (register-validator (validator-address principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? validators { validator-address: validator-address })) err-already-registered)
    (ok (map-set validators
      { validator-address: validator-address }
      {
        registration-block: burn-block-height,
        total-validations: u0,
        is-active: true
      }
    ))
  )
)

(define-public (deactivate-validator (validator-address principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? validators { validator-address: validator-address })
      validator-data
        (ok (map-set validators
          { validator-address: validator-address }
          (merge validator-data { is-active: false })
        ))
      err-invalid-validator
    )
  )
)

(define-public (update-reward-pool (new-amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set total-reward-pool new-amount))
  )
)

(define-public (set-category-multiplier (category (string-ascii 50)) (multiplier uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set category-multipliers
      { category: category }
      { multiplier: multiplier }
    ))
  )
)

(define-public (update-required-validators (count uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set required-validator-approvals count))
  )
)

;; Provider functions

(define-public (register-provider (organization-name (string-ascii 100)))
  (let
    (
      (provider-id (var-get next-provider-id))
    )
    (asserts! (is-none (map-get? provider-addresses { wallet-address: tx-sender })) err-already-registered)
    (map-set providers
      { provider-id: provider-id }
      {
        wallet-address: tx-sender,
        organization-name: organization-name,
        registration-block: burn-block-height,
        total-datasets: u0,
        approved-datasets: u0,
        reputation-score: u75,
        total-rewards-earned: u0,
        is-active: true
      }
    )
    (map-set provider-addresses
      { wallet-address: tx-sender }
      { provider-id: provider-id }
    )
    (var-set next-provider-id (+ provider-id u1))
    (ok provider-id)
  )
)

(define-public (submit-dataset (title (string-ascii 200)) (category (string-ascii 50)) (data-size-mb uint))
  (let
    (
      (provider-lookup (map-get? provider-addresses { wallet-address: tx-sender }))
      (dataset-id (var-get next-dataset-id))
    )
    (asserts! (is-some provider-lookup) err-invalid-provider)
    (let
      (
        (provider-id (get provider-id (unwrap-panic provider-lookup)))
        (provider-data (unwrap-panic (map-get? providers { provider-id: provider-id })))
      )
      (asserts! (get is-active provider-data) err-not-authorized)
      (map-set datasets
        { dataset-id: dataset-id }
        {
          provider-id: provider-id,
          title: title,
          category: category,
          data-size-mb: data-size-mb,
          submission-block: burn-block-height,
          quality-score: u0,
          validation-count: u0,
          total-stake-amount: u0,
          is-validated: false,
          is-approved: false,
          reward-claimed: false,
          reward-amount: u0
        }
      )
      (map-set providers
        { provider-id: provider-id }
        (merge provider-data { total-datasets: (+ (get total-datasets provider-data) u1) })
      )
      (var-set next-dataset-id (+ dataset-id u1))
      (ok dataset-id)
    )
  )
)

(define-public (claim-rewards (provider-id uint))
  (let
    (
      (provider-data (unwrap! (map-get? providers { provider-id: provider-id }) err-invalid-provider))
      (reward-data (get-pending-rewards provider-id))
      (pending-amount (get pending-amount reward-data))
    )
    (asserts! (is-eq (get wallet-address provider-data) tx-sender) err-not-authorized)
    (asserts! (> pending-amount u0) err-no-rewards)
    (asserts! (<= (+ (var-get distributed-rewards) pending-amount) (var-get total-reward-pool)) err-insufficient-balance)
    (map-set provider-rewards
      { provider-id: provider-id }
      { pending-amount: u0 }
    )
    (map-set providers
      { provider-id: provider-id }
      (merge provider-data { total-rewards-earned: (+ (get total-rewards-earned provider-data) pending-amount) })
    )
    (var-set distributed-rewards (+ (var-get distributed-rewards) pending-amount))
    (ok pending-amount)
  )
)

;; Validator functions

(define-public (validate-dataset (dataset-id uint) (quality-score uint) (approved bool) (comments (string-ascii 500)))
  (let
    (
      (dataset-data (unwrap! (map-get? datasets { dataset-id: dataset-id }) err-invalid-dataset))
      (validator-data (unwrap! (map-get? validators { validator-address: tx-sender }) err-invalid-validator))
    )
    (asserts! (get is-active validator-data) err-not-authorized)
    (asserts! (and (>= quality-score u0) (<= quality-score u100)) err-invalid-quality-score)
    (asserts! (is-none (map-get? dataset-validations { dataset-id: dataset-id, validator-address: tx-sender })) err-already-validated)
    (map-set dataset-validations
      { dataset-id: dataset-id, validator-address: tx-sender }
      {
        validation-block: burn-block-height,
        quality-score: quality-score,
        approved: approved,
        comments: comments
      }
    )
    (map-set validators
      { validator-address: tx-sender }
      (merge validator-data { total-validations: (+ (get total-validations validator-data) u1) })
    )
    (let
      (
        (new-validation-count (+ (get validation-count dataset-data) u1))
        (updated-quality-score (/ (+ (* (get quality-score dataset-data) (get validation-count dataset-data)) quality-score) new-validation-count))
      )
      (map-set datasets
        { dataset-id: dataset-id }
        (merge dataset-data
          {
            validation-count: new-validation-count,
            quality-score: updated-quality-score
          }
        )
      )
      (var-set next-validation-id (+ (var-get next-validation-id) u1))
      (ok true)
    )
  )
)

(define-public (approve-dataset (dataset-id uint))
  (let
    (
      (dataset-data (unwrap! (map-get? datasets { dataset-id: dataset-id }) err-invalid-dataset))
      (validator-data (unwrap! (map-get? validators { validator-address: tx-sender }) err-invalid-validator))
      (provider-data (unwrap! (map-get? providers { provider-id: (get provider-id dataset-data) }) err-invalid-provider))
    )
    (asserts! (get is-active validator-data) err-not-authorized)
    (asserts! (>= (get validation-count dataset-data) (var-get required-validator-approvals)) err-not-validated)
    (asserts! (>= (get quality-score dataset-data) min-quality-score) err-invalid-quality-score)
    (asserts! (not (get is-approved dataset-data)) err-already-validated)
    (let
      (
        (reward-amount (calculate-reward-amount
          (get quality-score dataset-data)
          (get category dataset-data)
          (get reputation-score provider-data)
        ))
        (current-pending (get pending-amount (get-pending-rewards (get provider-id dataset-data))))
      )
      (map-set datasets
        { dataset-id: dataset-id }
        (merge dataset-data
          {
            is-validated: true,
            is-approved: true,
            reward-amount: reward-amount
          }
        )
      )
      (map-set provider-rewards
        { provider-id: (get provider-id dataset-data) }
        { pending-amount: (+ current-pending reward-amount) }
      )
      (map-set providers
        { provider-id: (get provider-id dataset-data) }
        (merge provider-data { approved-datasets: (+ (get approved-datasets provider-data) u1) })
      )
      (unwrap-panic (update-provider-reputation (get provider-id dataset-data) (get quality-score dataset-data)))
      (ok reward-amount)
    )
  )
)

;; Community staking functions

(define-public (stake-on-dataset (dataset-id uint) (stake-amount uint))
  (let
    (
      (dataset-data (unwrap! (map-get? datasets { dataset-id: dataset-id }) err-invalid-dataset))
      (existing-stake (map-get? dataset-stakes { dataset-id: dataset-id, staker-address: tx-sender }))
    )
    (asserts! (>= stake-amount min-stake-amount) err-insufficient-stake)
    (asserts! (is-none existing-stake) err-already-staked)
    (map-set dataset-stakes
      { dataset-id: dataset-id, staker-address: tx-sender }
      {
        stake-amount: stake-amount,
        stake-block: burn-block-height,
        unlock-block: (+ burn-block-height stake-lock-period),
        rewards-earned: u0,
        is-active: true
      }
    )
    (map-set datasets
      { dataset-id: dataset-id }
      (merge dataset-data { total-stake-amount: (+ (get total-stake-amount dataset-data) stake-amount) })
    )
    (ok true)
  )
)

(define-public (unstake-from-dataset (dataset-id uint))
  (let
    (
      (stake-data (unwrap! (map-get? dataset-stakes { dataset-id: dataset-id, staker-address: tx-sender }) err-insufficient-stake))
      (dataset-data (unwrap! (map-get? datasets { dataset-id: dataset-id }) err-invalid-dataset))
    )
    (asserts! (get is-active stake-data) err-insufficient-stake)
    (asserts! (>= burn-block-height (get unlock-block stake-data)) err-stake-locked)
    (map-set dataset-stakes
      { dataset-id: dataset-id, staker-address: tx-sender }
      (merge stake-data { is-active: false })
    )
    (map-set datasets
      { dataset-id: dataset-id }
      (merge dataset-data { total-stake-amount: (- (get total-stake-amount dataset-data) (get stake-amount stake-data)) })
    )
    (ok (get stake-amount stake-data))
  )
)

;; title: open-data-rewards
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

