;; Tokenized Streetwear Brand Ownership DAO
;; Enables fans to co-own limited fashion drops with profit sharing

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-insufficient-balance (err u103))
(define-constant err-drop-inactive (err u104))
(define-constant err-drop-active (err u105))
(define-constant err-invalid-amount (err u106))
(define-constant err-no-tokens (err u107))
(define-constant err-sold-out (err u108))
(define-constant err-insufficient-payment (err u109))
(define-constant err-invalid-parameters (err u110))
(define-constant err-unauthorized (err u111))
(define-constant err-no-profits (err u112))
(define-constant err-transfer-failed (err u113))

;; Data Variables
(define-data-var next-drop-id uint u1)
(define-data-var next-proposal-id uint u1)
(define-data-var platform-fee-percentage uint u5) ;; 5% platform fee

;; Data Maps

;; Fashion Drop Structure
(define-map fashion-drops
  uint
  {
    creator: principal,
    name: (string-ascii 50),
    description: (string-ascii 256),
    token-price: uint,
    total-supply: uint,
    remaining-supply: uint,
    total-revenue: uint,
    total-distributed: uint,
    is-active: bool,
    created-at: uint
  }
)

;; Token Ownership Balances
(define-map token-balances
  { drop-id: uint, owner: principal }
  { balance: uint }
)

;; Total tokens owned per drop (for supply tracking)
(define-map total-tokens-issued
  uint
  uint
)

;; Profit claims tracking
(define-map claimed-profits
  { drop-id: uint, owner: principal }
  { amount: uint }
)

;; Governance proposals
(define-map proposals
  uint
  {
    proposer: principal,
    drop-id: uint,
    title: (string-ascii 100),
    description: (string-ascii 500),
    votes-for: uint,
    votes-against: uint,
    is-active: bool,
    created-at: uint
  }
)

;; Proposal votes tracking
(define-map proposal-votes
  { proposal-id: uint, voter: principal }
  { vote: bool, weight: uint }
)

;; Read-only functions

(define-read-only (get-drop-details (drop-id uint))
  (map-get? fashion-drops drop-id)
)

(define-read-only (get-token-balance (drop-id uint) (owner principal))
  (default-to 
    { balance: u0 }
    (map-get? token-balances { drop-id: drop-id, owner: owner })
  )
)

(define-read-only (get-total-tokens-issued (drop-id uint))
  (default-to u0 (map-get? total-tokens-issued drop-id))
)

(define-read-only (get-claimed-profits (drop-id uint) (owner principal))
  (default-to
    { amount: u0 }
    (map-get? claimed-profits { drop-id: drop-id, owner: owner })
  )
)

(define-read-only (get-proposal-details (proposal-id uint))
  (map-get? proposals proposal-id)
)

(define-read-only (get-user-vote (proposal-id uint) (voter principal))
  (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (calculate-available-profits (drop-id uint) (owner principal))
  (let
    (
      (drop-data (unwrap! (map-get? fashion-drops drop-id) (err err-not-found)))
      (token-data (get-token-balance drop-id owner))
      (tokens-owned (get balance token-data))
      (total-issued (get-total-tokens-issued drop-id))
      (claimed-data (get-claimed-profits drop-id owner))
      (already-claimed (get amount claimed-data))
      (total-revenue (get total-revenue drop-data))
    )
    (if (is-eq total-issued u0)
      (ok u0)
      (let
        (
          (total-entitled (/ (* total-revenue tokens-owned) total-issued))
          (available (if (> total-entitled already-claimed)
                        (- total-entitled already-claimed)
                        u0))
        )
        (ok available)
      )
    )
  )
)

(define-read-only (get-ownership-percentage (drop-id uint) (owner principal))
  (let
    (
      (token-data (get-token-balance drop-id owner))
      (tokens-owned (get balance token-data))
      (total-issued (get-total-tokens-issued drop-id))
    )
    (if (is-eq total-issued u0)
      (ok u0)
      (ok (/ (* tokens-owned u10000) total-issued)) ;; Returns percentage * 100 for precision
    )
  )
)

;; Public functions

(define-public (create-fashion-drop 
    (name (string-ascii 50))
    (description (string-ascii 256))
    (token-price uint)
    (total-supply uint)
  )
  (let
    (
      (drop-id (var-get next-drop-id))
    )
    (asserts! (> total-supply u0) err-invalid-parameters)
    (asserts! (> token-price u0) err-invalid-parameters)
    (asserts! (> (len name) u0) err-invalid-parameters)
    
    (map-set fashion-drops drop-id
      {
        creator: tx-sender,
        name: name,
        description: description,
        token-price: token-price,
        total-supply: total-supply,
        remaining-supply: total-supply,
        total-revenue: u0,
        total-distributed: u0,
        is-active: true,
        created-at: stacks-block-height
      }
    )
    
    (map-set total-tokens-issued drop-id u0)
    (var-set next-drop-id (+ drop-id u1))
    (ok drop-id)
  )
)

(define-public (purchase-tokens (drop-id uint) (amount uint))
  (let
    (
      (drop-data (unwrap! (map-get? fashion-drops drop-id) err-not-found))
      (current-balance (get balance (get-token-balance drop-id tx-sender)))
      (total-cost (* amount (get token-price drop-data)))
      (platform-fee (/ (* total-cost (var-get platform-fee-percentage)) u100))
      (revenue-to-drop (- total-cost platform-fee))
    )
    (asserts! (get is-active drop-data) err-drop-inactive)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= (get remaining-supply drop-data) amount) err-sold-out)
    
    ;; Transfer payment
    (try! (stx-transfer? total-cost tx-sender (as-contract tx-sender)))
    
    ;; Update token balance
    (map-set token-balances
      { drop-id: drop-id, owner: tx-sender }
      { balance: (+ current-balance amount) }
    )
    
    ;; Update total issued tokens
    (map-set total-tokens-issued drop-id
      (+ (get-total-tokens-issued drop-id) amount)
    )
    
    ;; Update drop data
    (map-set fashion-drops drop-id
      (merge drop-data {
        remaining-supply: (- (get remaining-supply drop-data) amount),
        total-revenue: (+ (get total-revenue drop-data) revenue-to-drop)
      })
    )
    
    (ok amount)
  )
)

(define-public (add-revenue-to-drop (drop-id uint) (amount uint))
  (let
    (
      (drop-data (unwrap! (map-get? fashion-drops drop-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get creator drop-data)) err-unauthorized)
    (asserts! (> amount u0) err-invalid-amount)
    
    ;; Transfer revenue to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Update drop revenue
    (map-set fashion-drops drop-id
      (merge drop-data {
        total-revenue: (+ (get total-revenue drop-data) amount)
      })
    )
    
    (ok true)
  )
)

(define-public (claim-profits (drop-id uint))
  (let
    (
      (drop-data (unwrap! (map-get? fashion-drops drop-id) err-not-found))
      (available-profits (unwrap! (calculate-available-profits drop-id tx-sender) err-no-profits))
      (claimed-data (get-claimed-profits drop-id tx-sender))
      (already-claimed (get amount claimed-data))
    )
    (asserts! (> available-profits u0) err-no-profits)
    
    ;; Transfer profits to token holder
    (try! (as-contract (stx-transfer? available-profits tx-sender (unwrap-panic (some tx-sender)))))
    
    ;; Update claimed profits
    (map-set claimed-profits
      { drop-id: drop-id, owner: tx-sender }
      { amount: (+ already-claimed available-profits) }
    )
    
    ;; Update total distributed
    (map-set fashion-drops drop-id
      (merge drop-data {
        total-distributed: (+ (get total-distributed drop-data) available-profits)
      })
    )
    
    (ok available-profits)
  )
)

(define-public (transfer-tokens (drop-id uint) (amount uint) (recipient principal))
  (let
    (
      (sender-balance (get balance (get-token-balance drop-id tx-sender)))
      (recipient-balance (get balance (get-token-balance drop-id recipient)))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= sender-balance amount) err-insufficient-balance)
    (asserts! (not (is-eq tx-sender recipient)) err-invalid-parameters)
    
    ;; Update sender balance
    (map-set token-balances
      { drop-id: drop-id, owner: tx-sender }
      { balance: (- sender-balance amount) }
    )
    
    ;; Update recipient balance
    (map-set token-balances
      { drop-id: drop-id, owner: recipient }
      { balance: (+ recipient-balance amount) }
    )
    
    (ok true)
  )
)

(define-public (toggle-drop-status (drop-id uint))
  (let
    (
      (drop-data (unwrap! (map-get? fashion-drops drop-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get creator drop-data)) err-unauthorized)
    
    (map-set fashion-drops drop-id
      (merge drop-data {
        is-active: (not (get is-active drop-data))
      })
    )
    
    (ok true)
  )
)

(define-public (create-proposal
    (drop-id uint)
    (title (string-ascii 100))
    (description (string-ascii 500))
  )
  (let
    (
      (proposal-id (var-get next-proposal-id))
      (drop-data (unwrap! (map-get? fashion-drops drop-id) err-not-found))
      (token-balance (get balance (get-token-balance drop-id tx-sender)))
    )
    (asserts! (> token-balance u0) err-no-tokens)
    (asserts! (> (len title) u0) err-invalid-parameters)
    
    (map-set proposals proposal-id
      {
        proposer: tx-sender,
        drop-id: drop-id,
        title: title,
        description: description,
        votes-for: u0,
        votes-against: u0,
        is-active: true,
        created-at: stacks-block-height
      }
    )
    
    (var-set next-proposal-id (+ proposal-id u1))
    (ok proposal-id)
  )
)

(define-public (vote-on-proposal (proposal-id uint) (vote-for bool))
  (let
    (
      (proposal-data (unwrap! (map-get? proposals proposal-id) err-not-found))
      (drop-id (get drop-id proposal-data))
      (token-balance (get balance (get-token-balance drop-id tx-sender)))
      (existing-vote (map-get? proposal-votes { proposal-id: proposal-id, voter: tx-sender }))
    )
    (asserts! (get is-active proposal-data) err-drop-inactive)
    (asserts! (> token-balance u0) err-no-tokens)
    (asserts! (is-none existing-vote) err-already-exists)
    
    ;; Record vote
    (map-set proposal-votes
      { proposal-id: proposal-id, voter: tx-sender }
      { vote: vote-for, weight: token-balance }
    )
    
    ;; Update proposal vote counts
    (if vote-for
      (map-set proposals proposal-id
        (merge proposal-data { votes-for: (+ (get votes-for proposal-data) token-balance) })
      )
      (map-set proposals proposal-id
        (merge proposal-data { votes-against: (+ (get votes-against proposal-data) token-balance) })
      )
    )
    
    (ok true)
  )
)

(define-public (close-proposal (proposal-id uint))
  (let
    (
      (proposal-data (unwrap! (map-get? proposals proposal-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get proposer proposal-data)) err-unauthorized)
    (asserts! (get is-active proposal-data) err-drop-inactive)
    
    (map-set proposals proposal-id
      (merge proposal-data { is-active: false })
    )
    
    (ok true)
  )
)

(define-public (update-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-fee u20) err-invalid-parameters) ;; Max 20% fee
    (var-set platform-fee-percentage new-fee)
    (ok true)
  )
)

(define-public (withdraw-platform-fees (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> amount u0) err-invalid-amount)
    (try! (as-contract (stx-transfer? amount tx-sender contract-owner)))
    (ok true)
  )
)

;; title: streetwear-ownership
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

