;; FiberProof - Cotton Batch Tokenization with Oracle-Verified Fair Trade and Sustainability Attestations
;; Enforces provenance and compliance across an on-chain supply chain.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-OWNER              (err u100))
(define-constant ERR-NOT-AUTHORIZED         (err u101))
(define-constant ERR-BATCH-NOT-FOUND        (err u102))
(define-constant ERR-BATCH-ALREADY-EXISTS   (err u103))
(define-constant ERR-INVALID-QUANTITY       (err u104))
(define-constant ERR-INVALID-PRICE          (err u105))
(define-constant ERR-ORACLE-NOT-REGISTERED  (err u106))
(define-constant ERR-ALREADY-ATTESTED       (err u107))
(define-constant ERR-NOT-ATTESTED           (err u108))
(define-constant ERR-TRANSFER-FAILED        (err u109))
(define-constant ERR-INVALID-STAGE          (err u110))
(define-constant ERR-BATCH-LOCKED           (err u111))
(define-constant ERR-INSUFFICIENT-FUNDS     (err u112))
(define-constant ERR-ORACLE-ALREADY-EXISTS  (err u113))
(define-constant ERR-SELF-TRANSFER          (err u114))
(define-constant ERR-INVALID-STRING         (err u115))
(define-constant ERR-CUSTODIAN-MISMATCH     (err u116))
(define-constant ERR-DISPUTE-ACTIVE         (err u117))
(define-constant ERR-NO-DISPUTE             (err u118))
(define-constant ERR-ATTESTATION-EXPIRED    (err u119))

;; Supply chain stages (uint)
(define-constant STAGE-HARVESTED    u1)
(define-constant STAGE-GINNED       u2)
(define-constant STAGE-SPUN         u3)
(define-constant STAGE-WOVEN        u4)
(define-constant STAGE-DYED         u5)
(define-constant STAGE-FINISHED     u6)
(define-constant STAGE-EXPORTED     u7)

;; Attestation flags (bitmask)
(define-constant ATTEST-FAIR-TRADE   u1)   ;; bit 0
(define-constant ATTEST-ORGANIC      u2)   ;; bit 1
(define-constant ATTEST-WATER-SAFE   u4)   ;; bit 2
(define-constant ATTEST-LABOR-SAFE   u8)   ;; bit 3
(define-constant ATTEST-CO2-NEUTRAL  u16)  ;; bit 4
(define-constant ATTEST-ALL          u31)  ;; all five flags set

;; Attestation validity window (~30 days at ~10 min/block)
(define-constant ATTESTATION-TTL u4320)

;; ============================================================
;; DATA VARS
;; ============================================================

(define-data-var next-batch-id    uint u1)
(define-data-var total-batches    uint u0)
(define-data-var platform-fee-bps uint u50)        ;; 0.5% default
(define-data-var treasury         principal CONTRACT-OWNER)
(define-data-var paused           bool false)
(define-data-var next-dispute-id  uint u1)

;; ============================================================
;; DATA MAPS
;; ============================================================

;; Core batch record
(define-map batches
  { batch-id: uint }
  {
    producer:          principal,
    custodian:         principal,   ;; current holder in supply chain
    origin-region:     (string-ascii 64),
    harvest-season:    (string-ascii 16),
    quantity-kg:       uint,
    price-per-kg:      uint,        ;; in microSTX
    current-stage:     uint,
    attestation-flags: uint,        ;; bitmask of verified attestations
    attestation-block: uint,        ;; block when attestation was last updated
    locked:            bool,        ;; true during active dispute
    dispute-id:        uint,        ;; 0 = no active dispute
    created-at:        uint,
    updated-at:        uint,
    metadata-uri:      (string-ascii 256)
  }
)

;; Registered oracles
(define-map oracles
  { oracle: principal }
  {
    name:          (string-ascii 64),
    active:        bool,
    attest-count:  uint,
    registered-at: uint
  }
)

;; Per-batch per-oracle attestation record
(define-map batch-attestations
  { batch-id: uint, oracle: principal }
  {
    flags:       uint,
    attested-at: uint,
    notes:       (string-ascii 256)
  }
)

;; Immutable supply chain transfer log
(define-map transfer-log
  { batch-id: uint, seq: uint }
  {
    from:           principal,
    to:             principal,
    stage:          uint,
    transferred-at: uint,
    notes:          (string-ascii 128)
  }
)

(define-map batch-transfer-count
  { batch-id: uint }
  { count: uint }
)

;; Authorised operators per supply chain stage
(define-map stage-operators
  { stage: uint, operator: principal }
  { authorized: bool }
)

;; Dispute records
(define-map disputes
  { dispute-id: uint }
  {
    batch-id:    uint,
    raised-by:   principal,
    reason:      (string-ascii 256),
    resolved:    bool,
    ruling:      (string-ascii 128),
    opened-at:   uint,
    resolved-at: uint
  }
)

;; Marketplace listings
(define-map listings
  { batch-id: uint }
  {
    seller:    principal,
    ask-price: uint,   ;; total price in microSTX
    listed-at: uint,
    active:    bool
  }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-oracle (who principal))
  (match (map-get? oracles { oracle: who })
    entry (get active entry)
    false
  )
)

(define-private (attestation-valid (batch-id uint))
  (match (map-get? batches { batch-id: batch-id })
    b (< (- stacks-block-height (get attestation-block b)) ATTESTATION-TTL)
    false
  )
)

(define-private (has-flag (flags uint) (flag uint))
  (> (bit-and flags flag) u0)
)

(define-private (stage-valid (stage uint))
  (and (>= stage STAGE-HARVESTED) (<= stage STAGE-EXPORTED))
)

(define-private (log-transfer
    (batch-id uint)
    (from     principal)
    (to       principal)
    (stage    uint)
    (notes    (string-ascii 128))
  )
  (let (
    (seq (default-to u0 (get count (map-get? batch-transfer-count { batch-id: batch-id }))))
  )
    (map-set transfer-log
      { batch-id: batch-id, seq: seq }
      {
        from:           from,
        to:             to,
        stage:          stage,
        transferred-at: stacks-block-height,
        notes:          notes
      }
    )
    (map-set batch-transfer-count { batch-id: batch-id } { count: (+ seq u1) })
  )
)

(define-private (apply-platform-fee (amount uint))
  (/ (* amount (var-get platform-fee-bps)) u10000)
)

;; ============================================================
;; ADMIN FUNCTIONS
;; ============================================================

(define-public (set-paused (state bool))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (var-set paused state)
    (ok state)
  )
)

(define-public (set-platform-fee (bps uint))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (asserts! (<= bps u500) ERR-INVALID-PRICE)   ;; max 5%
    (var-set platform-fee-bps bps)
    (ok bps)
  )
)

(define-public (set-treasury (new-treasury principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (var-set treasury new-treasury)
    (ok new-treasury)
  )
)

;; ============================================================
;; ORACLE MANAGEMENT
;; ============================================================

(define-public (register-oracle (oracle principal) (name (string-ascii 64)))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (asserts! (is-none (map-get? oracles { oracle: oracle })) ERR-ORACLE-ALREADY-EXISTS)
    (map-set oracles
      { oracle: oracle }
      {
        name:          name,
        active:        true,
        attest-count:  u0,
        registered-at: stacks-block-height
      }
    )
    (print { event: "oracle-registered", oracle: oracle, name: name })
    (ok true)
  )
)

(define-public (deactivate-oracle (oracle principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (let ((entry (unwrap! (map-get? oracles { oracle: oracle }) ERR-ORACLE-NOT-REGISTERED)))
      (map-set oracles { oracle: oracle } (merge entry { active: false }))
      (print { event: "oracle-deactivated", oracle: oracle })
      (ok true)
    )
  )
)

(define-public (reactivate-oracle (oracle principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (let ((entry (unwrap! (map-get? oracles { oracle: oracle }) ERR-ORACLE-NOT-REGISTERED)))
      (map-set oracles { oracle: oracle } (merge entry { active: true }))
      (print { event: "oracle-reactivated", oracle: oracle })
      (ok true)
    )
  )
)

;; ============================================================
;; STAGE OPERATOR MANAGEMENT
;; ============================================================

(define-public (authorize-stage-operator (stage uint) (operator principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (asserts! (stage-valid stage) ERR-INVALID-STAGE)
    (map-set stage-operators { stage: stage, operator: operator } { authorized: true })
    (print { event: "operator-authorized", stage: stage, operator: operator })
    (ok true)
  )
)

(define-public (revoke-stage-operator (stage uint) (operator principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (asserts! (stage-valid stage) ERR-INVALID-STAGE)
    (map-set stage-operators { stage: stage, operator: operator } { authorized: false })
    (print { event: "operator-revoked", stage: stage, operator: operator })
    (ok true)
  )
)

;; ============================================================
;; BATCH MINTING
;; ============================================================

(define-public (mint-batch
    (origin-region  (string-ascii 64))
    (harvest-season (string-ascii 16))
    (quantity-kg    uint)
    (price-per-kg   uint)
    (metadata-uri   (string-ascii 256))
  )
  (begin
    (asserts! (not (var-get paused)) ERR-BATCH-LOCKED)
    (asserts! (> quantity-kg u0) ERR-INVALID-QUANTITY)
    (asserts! (> price-per-kg u0) ERR-INVALID-PRICE)
    (let ((batch-id (var-get next-batch-id)))
      (map-set batches
        { batch-id: batch-id }
        {
          producer:          tx-sender,
          custodian:         tx-sender,
          origin-region:     origin-region,
          harvest-season:    harvest-season,
          quantity-kg:       quantity-kg,
          price-per-kg:      price-per-kg,
          current-stage:     STAGE-HARVESTED,
          attestation-flags: u0,
          attestation-block: u0,
          locked:            false,
          dispute-id:        u0,
          created-at:        stacks-block-height,
          updated-at:        stacks-block-height,
          metadata-uri:      metadata-uri
        }
      )
      (map-set batch-transfer-count { batch-id: batch-id } { count: u0 })
      (var-set next-batch-id (+ batch-id u1))
      (var-set total-batches (+ (var-get total-batches) u1))
      (print {
        event:         "batch-minted",
        batch-id:      batch-id,
        producer:      tx-sender,
        origin-region: origin-region,
        quantity-kg:   quantity-kg,
        price-per-kg:  price-per-kg
      })
      (ok batch-id)
    )
  )
)

;; ============================================================
;; ORACLE ATTESTATION
;; ============================================================

;; Oracle submits an attestation bitmask for a batch.
;; flags: bitwise OR of any ATTEST-* constants.
(define-public (attest-batch
    (batch-id uint)
    (flags    uint)
    (notes    (string-ascii 256))
  )
  (begin
    (asserts! (not (var-get paused)) ERR-BATCH-LOCKED)
    (asserts! (is-oracle tx-sender) ERR-ORACLE-NOT-REGISTERED)
    (asserts! (and (> flags u0) (<= flags ATTEST-ALL)) ERR-INVALID-STRING)
    (let (
      (batch   (unwrap! (map-get? batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
      (o-entry (unwrap! (map-get? oracles { oracle: tx-sender }) ERR-ORACLE-NOT-REGISTERED))
    )
      (asserts! (not (get locked batch)) ERR-BATCH-LOCKED)
      (let ((new-flags (bit-or (get attestation-flags batch) flags)))
        (map-set batches { batch-id: batch-id }
          (merge batch {
            attestation-flags: new-flags,
            attestation-block: stacks-block-height,
            updated-at:        stacks-block-height
          })
        )
        (map-set batch-attestations
          { batch-id: batch-id, oracle: tx-sender }
          {
            flags:       flags,
            attested-at: stacks-block-height,
            notes:       notes
          }
        )
        (map-set oracles { oracle: tx-sender }
          (merge o-entry { attest-count: (+ (get attest-count o-entry) u1) })
        )
        (print {
          event:     "batch-attested",
          batch-id:  batch-id,
          oracle:    tx-sender,
          flags:     flags,
          new-flags: new-flags
        })
        (ok new-flags)
      )
    )
  )
)

;; Oracle revokes its own attestation contribution for a batch.
(define-public (revoke-attestation (batch-id uint))
  (begin
    (asserts! (is-oracle tx-sender) ERR-ORACLE-NOT-REGISTERED)
    (let (
      (batch  (unwrap! (map-get? batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
      (attest (unwrap! (map-get? batch-attestations { batch-id: batch-id, oracle: tx-sender }) ERR-NOT-ATTESTED))
    )
      (asserts! (not (get locked batch)) ERR-BATCH-LOCKED)
      (let ((remaining-flags (bit-and (get attestation-flags batch) (bit-not (get flags attest)))))
        (map-set batches { batch-id: batch-id }
          (merge batch {
            attestation-flags: remaining-flags,
            updated-at:        stacks-block-height
          })
        )
        (map-delete batch-attestations { batch-id: batch-id, oracle: tx-sender })
        (print { event: "attestation-revoked", batch-id: batch-id, oracle: tx-sender, removed-flags: (get flags attest) })
        (ok remaining-flags)
      )
    )
  )
)

;; ============================================================
;; SUPPLY CHAIN TRANSFER
;; ============================================================

;; Transfer custodianship to the next supply chain participant.
;; Enforces:
;;   - caller is current custodian
;;   - recipient is registered for the target stage
;;   - a valid fair-trade attestation exists
;;   - stage can only move forward
(define-public (transfer-custody
    (batch-id  uint)
    (to        principal)
    (new-stage uint)
    (notes     (string-ascii 128))
  )
  (begin
    (asserts! (not (var-get paused)) ERR-BATCH-LOCKED)
    (asserts! (not (is-eq tx-sender to)) ERR-SELF-TRANSFER)
    (asserts! (stage-valid new-stage) ERR-INVALID-STAGE)
    (let ((batch (unwrap! (map-get? batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND)))
      (asserts! (is-eq tx-sender (get custodian batch)) ERR-CUSTODIAN-MISMATCH)
      (asserts! (not (get locked batch)) ERR-BATCH-LOCKED)
      (asserts! (>= new-stage (get current-stage batch)) ERR-INVALID-STAGE)
      (asserts! (has-flag (get attestation-flags batch) ATTEST-FAIR-TRADE) ERR-NOT-ATTESTED)
      (asserts! (attestation-valid batch-id) ERR-ATTESTATION-EXPIRED)
      (asserts!
        (default-to false
          (get authorized (map-get? stage-operators { stage: new-stage, operator: to }))
        )
        ERR-NOT-AUTHORIZED
      )
      (log-transfer batch-id tx-sender to new-stage notes)
      (map-set batches { batch-id: batch-id }
        (merge batch {
          custodian:     to,
          current-stage: new-stage,
          updated-at:    stacks-block-height
        })
      )
      (print {
        event:     "custody-transferred",
        batch-id:  batch-id,
        from:      tx-sender,
        to:        to,
        new-stage: new-stage
      })
      (ok true)
    )
  )
)

;; ============================================================
;; MARKETPLACE
;; ============================================================

;; List a batch for sale. Requires a fresh fair-trade attestation.
(define-public (list-batch (batch-id uint) (ask-price uint))
  (begin
    (asserts! (not (var-get paused)) ERR-BATCH-LOCKED)
    (asserts! (> ask-price u0) ERR-INVALID-PRICE)
    (let ((batch (unwrap! (map-get? batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND)))
      (asserts! (is-eq tx-sender (get custodian batch)) ERR-CUSTODIAN-MISMATCH)
      (asserts! (not (get locked batch)) ERR-BATCH-LOCKED)
      (asserts! (has-flag (get attestation-flags batch) ATTEST-FAIR-TRADE) ERR-NOT-ATTESTED)
      (asserts! (attestation-valid batch-id) ERR-ATTESTATION-EXPIRED)
      (map-set listings
        { batch-id: batch-id }
        {
          seller:    tx-sender,
          ask-price: ask-price,
          listed-at: stacks-block-height,
          active:    true
        }
      )
      (print { event: "batch-listed", batch-id: batch-id, seller: tx-sender, ask-price: ask-price })
      (ok true)
    )
  )
)

(define-public (cancel-listing (batch-id uint))
  (let ((listing (unwrap! (map-get? listings { batch-id: batch-id }) ERR-BATCH-NOT-FOUND)))
    (asserts! (is-eq tx-sender (get seller listing)) ERR-NOT-AUTHORIZED)
    (asserts! (get active listing) ERR-BATCH-NOT-FOUND)
    (map-set listings { batch-id: batch-id } (merge listing { active: false }))
    (print { event: "listing-cancelled", batch-id: batch-id })
    (ok true)
  )
)

;; Purchase a listed batch.
;; Platform fee goes to treasury; remainder goes to seller.
;; Custodianship transfers to the buyer immediately.
(define-public (purchase-batch (batch-id uint))
  (begin
    (asserts! (not (var-get paused)) ERR-BATCH-LOCKED)
    (let (
      (listing (unwrap! (map-get? listings { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
      (batch   (unwrap! (map-get? batches  { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
    )
      (asserts! (get active listing) ERR-BATCH-NOT-FOUND)
      (asserts! (not (is-eq tx-sender (get seller listing))) ERR-SELF-TRANSFER)
      (asserts! (not (get locked batch)) ERR-BATCH-LOCKED)
      (let (
        (price     (get ask-price listing))
        (fee       (apply-platform-fee price))
        (to-seller (- price fee))
      )
        (unwrap! (stx-transfer? fee tx-sender (var-get treasury)) ERR-TRANSFER-FAILED)
        (unwrap! (stx-transfer? to-seller tx-sender (get seller listing)) ERR-TRANSFER-FAILED)
        (map-set listings { batch-id: batch-id } (merge listing { active: false }))
        (map-set batches { batch-id: batch-id }
          (merge batch {
            custodian:  tx-sender,
            updated-at: stacks-block-height
          })
        )
        (log-transfer batch-id (get seller listing) tx-sender (get current-stage batch) "marketplace-purchase")
        (print {
          event:    "batch-purchased",
          batch-id: batch-id,
          buyer:    tx-sender,
          seller:   (get seller listing),
          price:    price,
          fee:      fee
        })
        (ok true)
      )
    )
  )
)

;; ============================================================
;; DISPUTE RESOLUTION
;; ============================================================

;; Producer or current custodian can raise a dispute, which locks the batch.
(define-public (raise-dispute (batch-id uint) (reason (string-ascii 256)))
  (begin
    (asserts! (not (var-get paused)) ERR-BATCH-LOCKED)
    (let ((batch (unwrap! (map-get? batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND)))
      (asserts! (not (get locked batch)) ERR-BATCH-LOCKED)
      (asserts!
        (or
          (is-eq tx-sender (get producer batch))
          (is-eq tx-sender (get custodian batch))
        )
        ERR-NOT-AUTHORIZED
      )
      (let ((dispute-id (var-get next-dispute-id)))
        (map-set disputes
          { dispute-id: dispute-id }
          {
            batch-id:    batch-id,
            raised-by:   tx-sender,
            reason:      reason,
            resolved:    false,
            ruling:      "",
            opened-at:   stacks-block-height,
            resolved-at: u0
          }
        )
        (map-set batches { batch-id: batch-id }
          (merge batch {
            locked:     true,
            dispute-id: dispute-id,
            updated-at: stacks-block-height
          })
        )
        (var-set next-dispute-id (+ dispute-id u1))
        (print {
          event:      "dispute-raised",
          batch-id:   batch-id,
          dispute-id: dispute-id,
          raised-by:  tx-sender
        })
        (ok dispute-id)
      )
    )
  )
)

;; Contract owner resolves a dispute. Pass unlock=true to re-enable the batch.
(define-public (resolve-dispute
    (dispute-id uint)
    (ruling     (string-ascii 128))
    (unlock     bool)
  )
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (let ((dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) ERR-NO-DISPUTE)))
      (asserts! (not (get resolved dispute)) ERR-NO-DISPUTE)
      (let ((batch (unwrap! (map-get? batches { batch-id: (get batch-id dispute) }) ERR-BATCH-NOT-FOUND)))
        (map-set disputes { dispute-id: dispute-id }
          (merge dispute {
            resolved:    true,
            ruling:      ruling,
            resolved-at: stacks-block-height
          })
        )
        (map-set batches { batch-id: (get batch-id dispute) }
          (merge batch {
            locked:     (not unlock),
            dispute-id: u0,
            updated-at: stacks-block-height
          })
        )
        (print {
          event:      "dispute-resolved",
          dispute-id: dispute-id,
          batch-id:   (get batch-id dispute),
          ruling:     ruling,
          unlocked:   unlock
        })
        (ok true)
      )
    )
  )
)

;; ============================================================
;; METADATA UPDATE
;; ============================================================

(define-public (update-metadata-uri (batch-id uint) (new-uri (string-ascii 256)))
  (let ((batch (unwrap! (map-get? batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND)))
    (asserts! (is-eq tx-sender (get producer batch)) ERR-NOT-AUTHORIZED)
    (asserts! (not (get locked batch)) ERR-BATCH-LOCKED)
    (map-set batches { batch-id: batch-id }
      (merge batch {
        metadata-uri: new-uri,
        updated-at:   stacks-block-height
      })
    )
    (print { event: "metadata-updated", batch-id: batch-id, new-uri: new-uri })
    (ok true)
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

(define-read-only (get-batch (batch-id uint))
  (map-get? batches { batch-id: batch-id })
)

(define-read-only (get-oracle-info (oracle principal))
  (map-get? oracles { oracle: oracle })
)

(define-read-only (get-batch-attestation (batch-id uint) (oracle principal))
  (map-get? batch-attestations { batch-id: batch-id, oracle: oracle })
)

(define-read-only (get-listing (batch-id uint))
  (map-get? listings { batch-id: batch-id })
)

(define-read-only (get-dispute (dispute-id uint))
  (map-get? disputes { dispute-id: dispute-id })
)

(define-read-only (get-transfer-log-entry (batch-id uint) (seq uint))
  (map-get? transfer-log { batch-id: batch-id, seq: seq })
)

(define-read-only (get-transfer-count (batch-id uint))
  (default-to u0 (get count (map-get? batch-transfer-count { batch-id: batch-id })))
)

(define-read-only (get-contract-stats)
  {
    total-batches:    (var-get total-batches),
    next-batch-id:    (var-get next-batch-id),
    platform-fee-bps: (var-get platform-fee-bps),
    treasury:         (var-get treasury),
    paused:           (var-get paused)
  }
)

;; Check whether a specific attestation flag is set for a batch.
(define-read-only (check-attestation-flag (batch-id uint) (flag uint))
  (match (map-get? batches { batch-id: batch-id })
    batch (has-flag (get attestation-flags batch) flag)
    false
  )
)

;; Returns true if the batch attestation was set within the TTL window.
(define-read-only (is-attestation-valid (batch-id uint))
  (attestation-valid batch-id)
)

;; Returns true only if all five sustainability flags are present AND fresh.
(define-read-only (is-fully-attested (batch-id uint))
  (match (map-get? batches { batch-id: batch-id })
    batch
      (and
        (is-eq (get attestation-flags batch) ATTEST-ALL)
        (attestation-valid batch-id)
      )
    false
  )
)

(define-read-only (is-stage-operator (stage uint) (operator principal))
  (default-to false (get authorized (map-get? stage-operators { stage: stage, operator: operator })))
)

;; Returns a 0-100 sustainability score. Each of the 5 flags contributes 20 points.
(define-read-only (get-sustainability-score (batch-id uint))
  (match (map-get? batches { batch-id: batch-id })
    batch
      (let ((flags (get attestation-flags batch)))
        (+
          (if (has-flag flags ATTEST-FAIR-TRADE)  u20 u0)
          (if (has-flag flags ATTEST-ORGANIC)     u20 u0)
          (if (has-flag flags ATTEST-WATER-SAFE)  u20 u0)
          (if (has-flag flags ATTEST-LABOR-SAFE)  u20 u0)
          (if (has-flag flags ATTEST-CO2-NEUTRAL) u20 u0)
        )
      )
    u0
  )
)

;; Returns the total face value of a batch in microSTX (quantity * price-per-kg).
(define-read-only (get-batch-value (batch-id uint))
  (match (map-get? batches { batch-id: batch-id })
    batch (* (get quantity-kg batch) (get price-per-kg batch))
    u0
  )
)
