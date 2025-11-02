;; Supply Chain Coordinator Smart Contract
;; Tracks product movement, authenticity verification, inventory management, and logistics coordination

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-invalid-quantity (err u105))
(define-constant err-not-partner (err u106))
(define-constant err-product-delivered (err u107))

;; Product Status Types
(define-constant status-manufactured u1)
(define-constant status-warehoused u2)
(define-constant status-in-transit u3)
(define-constant status-delivered u4)

;; Data Variables
(define-data-var product-nonce uint u0)
(define-data-var partner-nonce uint u0)
(define-data-var checkpoint-nonce uint u0)

;; Data Maps

;; Product Registry
(define-map products
    { product-id: uint }
    {
        manufacturer: principal,
        product-name: (string-ascii 100),
        batch-number: (string-ascii 50),
        manufacture-date: uint,
        current-status: uint,
        current-holder: principal,
        authenticity-hash: (buff 32),
        is-delivered: bool,
        created-at: uint
    }
)

;; Logistics Partners Registry
(define-map logistics-partners
    { partner-id: uint }
    {
        partner-address: principal,
        partner-name: (string-ascii 100),
        is-active: bool,
        registered-at: uint
    }
)

;; Partner Authorization
(define-map authorized-partners
    { partner-address: principal }
    { partner-id: uint, is-authorized: bool }
)

;; Inventory Tracking
(define-map warehouse-inventory
    { warehouse-id: (string-ascii 50), product-id: uint }
    {
        quantity: uint,
        location: (string-ascii 100),
        last-updated: uint,
        alert-threshold: uint
    }
)

;; Product Checkpoints
(define-map product-checkpoints
    { checkpoint-id: uint }
    {
        product-id: uint,
        status: uint,
        location: (string-ascii 100),
        handler: principal,
        timestamp: uint,
        notes: (string-ascii 200)
    }
)

;; Product Checkpoint Index
(define-map product-checkpoint-index
    { product-id: uint, checkpoint-number: uint }
    { checkpoint-id: uint }
)

;; Checkpoint Counter per Product
(define-map product-checkpoint-count
    { product-id: uint }
    { count: uint }
)

;; Delivery Confirmations
(define-map delivery-records
    { product-id: uint }
    {
        recipient: principal,
        delivery-date: uint,
        confirmed-by: principal,
        signature-hash: (buff 32)
    }
)

;; Read-only functions

(define-read-only (get-product (product-id uint))
    (map-get? products { product-id: product-id })
)

(define-read-only (get-logistics-partner (partner-id uint))
    (map-get? logistics-partners { partner-id: partner-id })
)

(define-read-only (is-authorized-partner (partner-address principal))
    (default-to false 
        (get is-authorized 
            (map-get? authorized-partners { partner-address: partner-address })
        )
    )
)

(define-read-only (get-inventory (warehouse-id (string-ascii 50)) (product-id uint))
    (map-get? warehouse-inventory { warehouse-id: warehouse-id, product-id: product-id })
)

(define-read-only (get-checkpoint (checkpoint-id uint))
    (map-get? product-checkpoints { checkpoint-id: checkpoint-id })
)

(define-read-only (get-product-checkpoint-count (product-id uint))
    (default-to u0
        (get count (map-get? product-checkpoint-count { product-id: product-id }))
    )
)

(define-read-only (get-product-checkpoint-by-index (product-id uint) (checkpoint-number uint))
    (match (map-get? product-checkpoint-index { product-id: product-id, checkpoint-number: checkpoint-number })
        index-data (map-get? product-checkpoints { checkpoint-id: (get checkpoint-id index-data) })
        none
    )
)

(define-read-only (get-delivery-record (product-id uint))
    (map-get? delivery-records { product-id: product-id })
)

(define-read-only (verify-product-authenticity (product-id uint) (provided-hash (buff 32)))
    (match (map-get? products { product-id: product-id })
        product (ok (is-eq (get authenticity-hash product) provided-hash))
        (err err-not-found)
    )
)

;; Public functions

;; Register new product
(define-public (register-product 
    (product-name (string-ascii 100))
    (batch-number (string-ascii 50))
    (authenticity-hash (buff 32))
)
    (let
        (
            (product-id (+ (var-get product-nonce) u1))
            (current-height stacks-block-height)
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set products
            { product-id: product-id }
            {
                manufacturer: tx-sender,
                product-name: product-name,
                batch-number: batch-number,
                manufacture-date: current-height,
                current-status: status-manufactured,
                current-holder: tx-sender,
                authenticity-hash: authenticity-hash,
                is-delivered: false,
                created-at: current-height
            }
        )
        (var-set product-nonce product-id)
        (unwrap! (add-checkpoint product-id status-manufactured "Manufacturing Facility" "Product manufactured") (err u108))
        (ok product-id)
    )
)

;; Register logistics partner
(define-public (register-logistics-partner (partner-address principal) (partner-name (string-ascii 100)))
    (let
        (
            (partner-id (+ (var-get partner-nonce) u1))
            (current-height stacks-block-height)
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-none (map-get? authorized-partners { partner-address: partner-address })) err-already-exists)
        (map-set logistics-partners
            { partner-id: partner-id }
            {
                partner-address: partner-address,
                partner-name: partner-name,
                is-active: true,
                registered-at: current-height
            }
        )
        (map-set authorized-partners
            { partner-address: partner-address }
            { partner-id: partner-id, is-authorized: true }
        )
        (var-set partner-nonce partner-id)
        (ok partner-id)
    )
)

;; Update product status
(define-public (update-product-status 
    (product-id uint)
    (new-status uint)
    (location (string-ascii 100))
    (notes (string-ascii 200))
)
    (let
        (
            (product (unwrap! (map-get? products { product-id: product-id }) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-authorized-partner tx-sender)) err-unauthorized)
        (asserts! (not (get is-delivered product)) err-product-delivered)
        (asserts! (and (>= new-status status-manufactured) (<= new-status status-delivered)) err-invalid-status)
        (map-set products
            { product-id: product-id }
            (merge product {
                current-status: new-status,
                current-holder: tx-sender,
                is-delivered: (is-eq new-status status-delivered)
            })
        )
        (unwrap! (add-checkpoint product-id new-status location notes) (err u108))
        (ok true)
    )
)

;; Transfer custody
(define-public (transfer-custody (product-id uint) (new-holder principal) (location (string-ascii 100)))
    (let
        (
            (product (unwrap! (map-get? products { product-id: product-id }) err-not-found))
        )
        (asserts! (or (is-eq tx-sender (get current-holder product)) (is-eq tx-sender contract-owner)) err-unauthorized)
        (asserts! (not (get is-delivered product)) err-product-delivered)
        (map-set products
            { product-id: product-id }
            (merge product { current-holder: new-holder })
        )
        (unwrap! (add-checkpoint product-id (get current-status product) location "Custody transferred") (err u108))
        (ok true)
    )
)

;; Update inventory
(define-public (update-inventory 
    (warehouse-id (string-ascii 50))
    (product-id uint)
    (quantity uint)
    (location (string-ascii 100))
    (alert-threshold uint)
)
    (let
        (
            (current-height stacks-block-height)
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-authorized-partner tx-sender)) err-unauthorized)
        (map-set warehouse-inventory
            { warehouse-id: warehouse-id, product-id: product-id }
            {
                quantity: quantity,
                location: location,
                last-updated: current-height,
                alert-threshold: alert-threshold
            }
        )
        (ok true)
    )
)

;; Confirm delivery
(define-public (confirm-delivery (product-id uint) (recipient principal) (signature-hash (buff 32)))
    (let
        (
            (product (unwrap! (map-get? products { product-id: product-id }) err-not-found))
            (current-height stacks-block-height)
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-authorized-partner tx-sender)) err-unauthorized)
        (asserts! (not (get is-delivered product)) err-product-delivered)
        (map-set products
            { product-id: product-id }
            (merge product {
                current-status: status-delivered,
                is-delivered: true
            })
        )
        (map-set delivery-records
            { product-id: product-id }
            {
                recipient: recipient,
                delivery-date: current-height,
                confirmed-by: tx-sender,
                signature-hash: signature-hash
            }
        )
        (unwrap! (add-checkpoint product-id status-delivered "Final Destination" "Product delivered") (err u108))
        (ok true)
    )
)

;; Deactivate logistics partner
(define-public (deactivate-partner (partner-address principal))
    (let
        (
            (auth-data (unwrap! (map-get? authorized-partners { partner-address: partner-address }) err-not-found))
            (partner-id (get partner-id auth-data))
            (partner (unwrap! (map-get? logistics-partners { partner-id: partner-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set logistics-partners
            { partner-id: partner-id }
            (merge partner { is-active: false })
        )
        (map-set authorized-partners
            { partner-address: partner-address }
            (merge auth-data { is-authorized: false })
        )
        (ok true)
    )
)

;; Private functions

(define-private (add-checkpoint 
    (product-id uint)
    (status uint)
    (location (string-ascii 100))
    (notes (string-ascii 200))
)
    (let
        (
            (checkpoint-id (+ (var-get checkpoint-nonce) u1))
            (current-count (get-product-checkpoint-count product-id))
            (new-count (+ current-count u1))
            (current-height stacks-block-height)
        )
        (map-set product-checkpoints
            { checkpoint-id: checkpoint-id }
            {
                product-id: product-id,
                status: status,
                location: location,
                handler: tx-sender,
                timestamp: current-height,
                notes: notes
            }
        )
        (map-set product-checkpoint-index
            { product-id: product-id, checkpoint-number: new-count }
            { checkpoint-id: checkpoint-id }
        )
        (map-set product-checkpoint-count
            { product-id: product-id }
            { count: new-count }
        )
        (var-set checkpoint-nonce checkpoint-id)
        (ok checkpoint-id)
    )
)

