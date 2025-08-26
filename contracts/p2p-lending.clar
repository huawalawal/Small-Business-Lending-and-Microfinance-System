;; Peer-to-Peer Lending Contract
;; Enables community investment and diversified lending pools

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u400))
(define-constant ERR-POOL-NOT-FOUND (err u401))
(define-constant ERR-INSUFFICIENT-FUNDS (err u402))
(define-constant ERR-INVALID-AMOUNT (err u403))
(define-constant ERR-POOL-FULL (err u404))
(define-constant ERR-INVESTMENT-NOT-FOUND (err u405))
(define-constant ERR-POOL-NOT-ACTIVE (err u406))

;; Pool and investment limits
(define-constant MIN-INVESTMENT u1000)
(define-constant MAX-POOL-SIZE u1000000)
(define-constant MAX-INVESTORS-PER-POOL u50)
(define-constant PLATFORM-FEE-RATE u100) ;; 1%

;; Data Variables
(define-data-var next-pool-id uint u1)
(define-data-var total-pools-created uint u0)
(define-data-var total-investments uint u0)
(define-data-var platform-fee-collected uint u0)

;; Data Maps
(define-map lending-pools
  { pool-id: uint }
  {
    pool-name: (string-ascii 100),
    target-amount: uint,
    current-amount: uint,
    interest-rate: uint,
    term-months: uint,
    risk-level: (string-ascii 20),
    status: (string-ascii 20),
    created-date: uint,
    funding-deadline: uint,
    loan-purpose: (string-ascii 200),
    borrower: principal,
    investor-count: uint,
    min-investment: uint,
    expected-return: uint
  }
)

(define-map pool-investments
  { pool-id: uint, investor: principal }
  {
    amount-invested: uint,
    investment-date: uint,
    expected-return: uint,
    returns-received: uint,
    status: (string-ascii 20),
    investment-percentage: uint
  }
)

(define-map investor-portfolios
  { investor: principal }
  {
    total-invested: uint,
    active-investments: uint,
    completed-investments: uint,
    total-returns: uint,
    average-return-rate: uint,
    risk-preference: (string-ascii 20),
    last-investment-date: uint
  }
)

(define-map pool-returns
  { pool-id: uint }
  {
    total-repaid: uint,
    returns-distributed: uint,
    remaining-balance: uint,
    payment-schedule: (list 12 uint),
    next-distribution-date: uint,
    distribution-count: uint,
    status: (string-ascii 20)
  }
)

;; Private Functions
(define-private (is-authorized (user principal))
  (or (is-eq user CONTRACT-OWNER) (is-eq user tx-sender))
)

(define-private (calculate-expected-return (amount uint) (rate uint) (months uint))
  (let ((annual-return (/ (* amount rate) u10000)))
    (/ (* annual-return months) u12)
  )
)

(define-private (calculate-investment-percentage (investment uint) (total uint))
  (if (> total u0)
    (/ (* investment u10000) total)
    u0
  )
)

;; Public Functions

;; Create a new lending pool
(define-public (create-lending-pool
  (pool-name (string-ascii 100))
  (target-amount uint)
  (interest-rate uint)
  (term-months uint)
  (risk-level (string-ascii 20))
  (loan-purpose (string-ascii 200))
  (funding-deadline uint)
  (min-investment uint)
)
  (let ((pool-id (var-get next-pool-id)))
    (asserts! (> target-amount u0) ERR-INVALID-AMOUNT)
    (asserts! (<= target-amount MAX-POOL-SIZE) ERR-INVALID-AMOUNT)
    (asserts! (> interest-rate u0) ERR-INVALID-AMOUNT)
    (asserts! (> term-months u0) ERR-INVALID-AMOUNT)
    (asserts! (>= min-investment MIN-INVESTMENT) ERR-INVALID-AMOUNT)
    (asserts! (> funding-deadline block-height) ERR-INVALID-AMOUNT)

    (map-set lending-pools
      { pool-id: pool-id }
      {
        pool-name: pool-name,
        target-amount: target-amount,
        current-amount: u0,
        interest-rate: interest-rate,
        term-months: term-months,
        risk-level: risk-level,
        status: "funding",
        created-date: block-height,
        funding-deadline: funding-deadline,
        loan-purpose: loan-purpose,
        borrower: tx-sender,
        investor-count: u0,
        min-investment: min-investment,
        expected-return: (calculate-expected-return target-amount interest-rate term-months)
      }
    )

    (var-set next-pool-id (+ pool-id u1))
    (var-set total-pools-created (+ (var-get total-pools-created) u1))
    (ok pool-id)
  )
)

;; Invest in a lending pool
(define-public (invest-in-pool (pool-id uint) (amount uint))
  (let (
    (pool (unwrap! (map-get? lending-pools { pool-id: pool-id }) ERR-POOL-NOT-FOUND))
    (existing-investment (map-get? pool-investments { pool-id: pool-id, investor: tx-sender }))
    (new-total (+ (get current-amount pool) amount))
    (expected-return (calculate-expected-return amount (get interest-rate pool) (get term-months pool)))
    (investment-percentage (calculate-investment-percentage amount (get target-amount pool)))
  )
    (asserts! (is-eq (get status pool) "funding") ERR-POOL-NOT-ACTIVE)
    (asserts! (>= amount (get min-investment pool)) ERR-INVALID-AMOUNT)
    (asserts! (<= new-total (get target-amount pool)) ERR-POOL-FULL)
    (asserts! (< (get investor-count pool) MAX-INVESTORS-PER-POOL) ERR-POOL-FULL)
    (asserts! (< block-height (get funding-deadline pool)) ERR-INVALID-AMOUNT)

    ;; Update or create investment record
    (match existing-investment
      current-investment
      ;; Update existing investment
      (map-set pool-investments
        { pool-id: pool-id, investor: tx-sender }
        (merge current-investment {
          amount-invested: (+ (get amount-invested current-investment) amount),
          expected-return: (+ (get expected-return current-investment) expected-return),
          investment-percentage: (+ (get investment-percentage current-investment) investment-percentage)
        })
      )
      ;; Create new investment
      (begin
        (map-set pool-investments
          { pool-id: pool-id, investor: tx-sender }
          {
            amount-invested: amount,
            investment-date: block-height,
            expected-return: expected-return,
            returns-received: u0,
            status: "active",
            investment-percentage: investment-percentage
          }
        )
        ;; Update pool investor count
        (map-set lending-pools
          { pool-id: pool-id }
          (merge pool { investor-count: (+ (get investor-count pool) u1) })
        )
      )
    )

    ;; Update pool current amount
    (map-set lending-pools
      { pool-id: pool-id }
      (merge pool {
        current-amount: new-total,
        status: (if (is-eq new-total (get target-amount pool)) "funded" "funding")
      })
    )

    ;; Update investor portfolio
    (let ((portfolio (default-to
      { total-invested: u0, active-investments: u0, completed-investments: u0,
        total-returns: u0, average-return-rate: u0, risk-preference: "moderate",
        last-investment-date: u0 }
      (map-get? investor-portfolios { investor: tx-sender }))))
      (map-set investor-portfolios
        { investor: tx-sender }
        (merge portfolio {
          total-invested: (+ (get total-invested portfolio) amount),
          active-investments: (if (is-none existing-investment)
                                (+ (get active-investments portfolio) u1)
                                (get active-investments portfolio)),
          last-investment-date: block-height
        })
      )
    )

    (var-set total-investments (+ (var-get total-investments) u1))
    (ok true)
  )
)

;; Distribute returns to investors
(define-public (distribute-returns (pool-id uint) (total-amount uint))
  (let (
    (pool (unwrap! (map-get? lending-pools { pool-id: pool-id }) ERR-POOL-NOT-FOUND))
    (returns-info (default-to
      { total-repaid: u0, returns-distributed: u0, remaining-balance: u0,
        payment-schedule: (list), next-distribution-date: u0, distribution-count: u0, status: "active" }
      (map-get? pool-returns { pool-id: pool-id })))
    (platform-fee (/ (* total-amount PLATFORM-FEE-RATE) u10000))
    (distributable-amount (- total-amount platform-fee))
  )
    (asserts! (is-authorized tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status pool) "funded") ERR-POOL-NOT-ACTIVE)
    (asserts! (> total-amount u0) ERR-INVALID-AMOUNT)

    ;; Update returns tracking
    (map-set pool-returns
      { pool-id: pool-id }
      (merge returns-info {
        total-repaid: (+ (get total-repaid returns-info) total-amount),
        returns-distributed: (+ (get returns-distributed returns-info) distributable-amount),
        remaining-balance: (- (+ (get remaining-balance returns-info) distributable-amount) distributable-amount),
        distribution-count: (+ (get distribution-count returns-info) u1),
        next-distribution-date: (+ block-height u4320)
      })
    )

    ;; Update platform fee collection
    (var-set platform-fee-collected (+ (var-get platform-fee-collected) platform-fee))

    (ok { distributed: distributable-amount, platform-fee: platform-fee })
  )
)

;; Withdraw investment returns
(define-public (withdraw-returns (pool-id uint))
  (let (
    (investment (unwrap! (map-get? pool-investments { pool-id: pool-id, investor: tx-sender }) ERR-INVESTMENT-NOT-FOUND))
    (pool (unwrap! (map-get? lending-pools { pool-id: pool-id }) ERR-POOL-NOT-FOUND))
    (returns-info (unwrap! (map-get? pool-returns { pool-id: pool-id }) ERR-POOL-NOT-FOUND))
    (investor-share (/ (* (get returns-distributed returns-info) (get investment-percentage investment)) u10000))
    (available-returns (- investor-share (get returns-received investment)))
  )
    (asserts! (> available-returns u0) ERR-INSUFFICIENT-FUNDS)

    ;; Update investment record
    (map-set pool-investments
      { pool-id: pool-id, investor: tx-sender }
      (merge investment {
        returns-received: (+ (get returns-received investment) available-returns)
      })
    )

    ;; Update investor portfolio
    (let ((portfolio (unwrap! (map-get? investor-portfolios { investor: tx-sender }) ERR-INVESTMENT-NOT-FOUND)))
      (map-set investor-portfolios
        { investor: tx-sender }
        (merge portfolio {
          total-returns: (+ (get total-returns portfolio) available-returns)
        })
      )
    )

    (ok available-returns)
  )
)

;; Read-only functions

;; Get lending pool details
(define-read-only (get-lending-pool (pool-id uint))
  (map-get? lending-pools { pool-id: pool-id })
)

;; Get investment details
(define-read-only (get-investment (pool-id uint) (investor principal))
  (map-get? pool-investments { pool-id: pool-id, investor: investor })
)

;; Get investor portfolio
(define-read-only (get-investor-portfolio (investor principal))
  (map-get? investor-portfolios { investor: investor })
)

;; Get pool returns information
(define-read-only (get-pool-returns (pool-id uint))
  (map-get? pool-returns { pool-id: pool-id })
)

;; Get platform statistics
(define-read-only (get-platform-stats)
  {
    total-pools: (var-get total-pools-created),
    total-investments: (var-get total-investments),
    platform-fees: (var-get platform-fee-collected),
    next-pool-id: (var-get next-pool-id)
  }
)
