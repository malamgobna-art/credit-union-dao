;; Credit Union DAO - Member-Owned Savings and Lending Platform
;; A decentralized credit union with transparent governance

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-not-authorized (err u100))
(define-constant err-already-member (err u101))
(define-constant err-not-member (err u102))
(define-constant err-insufficient-balance (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-loan-not-found (err u105))
(define-constant err-loan-already-approved (err u106))
(define-constant err-loan-not-approved (err u107))
(define-constant err-insufficient-collateral (err u108))
(define-constant err-already-voted (err u109))
(define-constant err-loan-active (err u110))
(define-constant err-invalid-loan-status (err u111))
(define-constant err-repayment-exceeded (err u112))
(define-constant err-proposal-not-found (err u113))
(define-constant err-voting-ended (err u114))
(define-constant err-voting-active (err u115))
(define-constant err-quorum-not-met (err u116))
(define-constant err-minimum-deposit-required (err u117))
(define-constant err-withdrawal-locked (err u118))

;; Configuration constants
(define-constant minimum-membership-deposit u1000000) ;; 1 STX in microSTX
(define-constant minimum-balance-required u500000) ;; 0.5 STX
(define-constant loan-approval-threshold u60) ;; 60% approval needed
(define-constant quorum-percentage u30) ;; 30% of members must vote
(define-constant annual-interest-rate u5) ;; 5% annual interest
(define-constant loan-collateral-ratio u150) ;; 150% collateral required
(define-constant withdrawal-lock-period u144) ;; ~24 hours in blocks
(define-constant max-loan-term u52560) ;; ~1 year in blocks

;; Data Variables
(define-data-var total-members uint u0)
(define-data-var total-deposits uint u0)
(define-data-var total-loans-issued uint u0)
(define-data-var loan-id-nonce uint u0)
(define-data-var proposal-id-nonce uint u0)
(define-data-var treasury-reserve uint u0)
(define-data-var accumulated-interest uint u0)

;; Member data structure
(define-map members
  principal
  {
    deposit-balance: uint,
    available-balance: uint,
    collateral-locked: uint,
    shares: uint,
    join-block: uint,
    last-interest-claim: uint,
    is-active: bool,
    total-borrowed: uint,
    total-repaid: uint,
    withdrawal-request-block: uint
  }
)

;; Loan data structure
(define-map loans
  uint
  {
    borrower: principal,
    amount: uint,
    collateral: uint,
    interest-rate: uint,
    term-blocks: uint,
    amount-repaid: uint,
    start-block: uint,
    due-block: uint,
    status: (string-ascii 20),
    approval-votes: uint,
    rejection-votes: uint,
    total-votes: uint
  }
)

;; Loan votes tracking
(define-map loan-votes
  { loan-id: uint, voter: principal }
  { vote: bool, vote-block: uint }
)

;; Governance proposal structure
(define-map proposals
  uint
  {
    proposer: principal,
    title: (string-ascii 50),
    description: (string-ascii 200),
    parameter-to-change: (string-ascii 30),
    new-value: uint,
    yes-votes: uint,
    no-votes: uint,
    total-votes: uint,
    start-block: uint,
    end-block: uint,
    executed: bool,
    passed: bool
  }
)

;; Proposal votes tracking
(define-map proposal-votes
  { proposal-id: uint, voter: principal }
  { vote: bool }
)

;; Interest distribution tracking
(define-map interest-earned
  principal
  uint
)

;; Read-only functions

(define-read-only (get-member (member principal))
  (map-get? members member)
)

(define-read-only (get-loan (loan-id uint))
  (map-get? loans loan-id)
)

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

(define-read-only (get-total-members)
  (var-get total-members)
)

(define-read-only (get-total-deposits)
  (var-get total-deposits)
)

(define-read-only (get-treasury-reserve)
  (var-get treasury-reserve)
)

(define-read-only (get-member-voting-power (member principal))
  (let ((member-data (unwrap! (map-get? members member) u0)))
    (if (get is-active member-data) u1 u0)
  )
)

(define-read-only (calculate-interest (principal-amount uint) (blocks-elapsed uint))
  (let (
    (annual-blocks u52560)
    (interest-numerator (* (* principal-amount annual-interest-rate) blocks-elapsed))
    (interest-denominator (* u100 annual-blocks))
  )
    (/ interest-numerator interest-denominator)
  )
)

(define-read-only (get-accrued-interest (member principal))
  (let (
    (member-data (unwrap! (map-get? members member) u0))
    (last-claim (get last-interest-claim member-data))
    (balance (get available-balance member-data))
    (blocks-elapsed (- stacks-block-height last-claim))
  )
    (calculate-interest balance blocks-elapsed)
  )
)

(define-read-only (get-loan-status (loan-id uint))
  (let ((loan-data (unwrap! (map-get? loans loan-id) "not-found")))
    (get status loan-data)
  )
)

(define-read-only (has-voted-on-loan (loan-id uint) (voter principal))
  (is-some (map-get? loan-votes { loan-id: loan-id, voter: voter }))
)

(define-read-only (has-voted-on-proposal (proposal-id uint) (voter principal))
  (is-some (map-get? proposal-votes { proposal-id: proposal-id, voter: voter }))
)

(define-read-only (calculate-required-collateral (loan-amount uint))
  (/ (* loan-amount loan-collateral-ratio) u100)
)

;; Public functions

;; Register as a new member
(define-public (register-member (initial-deposit uint))
  (let (
    (caller tx-sender)
    (current-block stacks-block-height)
  )
    (asserts! (>= initial-deposit minimum-membership-deposit) err-minimum-deposit-required)
    (asserts! (is-none (map-get? members caller)) err-already-member)
    
    ;; Transfer initial deposit to contract
    (try! (stx-transfer? initial-deposit caller (as-contract tx-sender)))
    
    ;; Create member record
    (map-set members caller {
      deposit-balance: initial-deposit,
      available-balance: initial-deposit,
      collateral-locked: u0,
      shares: initial-deposit,
      join-block: current-block,
      last-interest-claim: current-block,
      is-active: true,
      total-borrowed: u0,
      total-repaid: u0,
      withdrawal-request-block: u0
    })
    
    ;; Update totals
    (var-set total-members (+ (var-get total-members) u1))
    (var-set total-deposits (+ (var-get total-deposits) initial-deposit))
    (var-set treasury-reserve (+ (var-get treasury-reserve) initial-deposit))
    
    (ok true)
  )
)

;; Deposit additional funds
(define-public (deposit (amount uint))
  (let (
    (caller tx-sender)
    (member-data (unwrap! (map-get? members caller) err-not-member))
  )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (get is-active member-data) err-not-authorized)
    
    ;; Transfer funds to contract
    (try! (stx-transfer? amount caller (as-contract tx-sender)))
    
    ;; Update member balances
    (map-set members caller (merge member-data {
      deposit-balance: (+ (get deposit-balance member-data) amount),
      available-balance: (+ (get available-balance member-data) amount),
      shares: (+ (get shares member-data) amount)
    }))
    
    ;; Update totals
    (var-set total-deposits (+ (var-get total-deposits) amount))
    (var-set treasury-reserve (+ (var-get treasury-reserve) amount))
    
    (ok true)
  )
)

;; Request withdrawal (initiates time lock)
(define-public (request-withdrawal)
  (let (
    (caller tx-sender)
    (member-data (unwrap! (map-get? members caller) err-not-member))
    (current-block stacks-block-height)
  )
    (asserts! (get is-active member-data) err-not-authorized)
    
    (map-set members caller (merge member-data {
      withdrawal-request-block: current-block
    }))
    
    (ok true)
  )
)

;; Withdraw funds after time lock
(define-public (withdraw (amount uint))
  (let (
    (caller tx-sender)
    (member-data (unwrap! (map-get? members caller) err-not-member))
    (current-block stacks-block-height)
    (withdrawal-requested (get withdrawal-request-block member-data))
    (available (get available-balance member-data))
  )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (get is-active member-data) err-not-authorized)
    (asserts! (> withdrawal-requested u0) err-withdrawal-locked)
    (asserts! (>= (- current-block withdrawal-requested) withdrawal-lock-period) err-withdrawal-locked)
    (asserts! (>= available amount) err-insufficient-balance)
    (asserts! (>= (- available amount) minimum-balance-required) err-insufficient-balance)
    
    ;; Transfer funds from contract
    (try! (as-contract (stx-transfer? amount tx-sender caller)))
    
    ;; Update member balances
    (map-set members caller (merge member-data {
      deposit-balance: (- (get deposit-balance member-data) amount),
      available-balance: (- available amount),
      withdrawal-request-block: u0
    }))
    
    ;; Update totals
    (var-set total-deposits (- (var-get total-deposits) amount))
    (var-set treasury-reserve (- (var-get treasury-reserve) amount))
    
    (ok true)
  )
)

;; Apply for a loan
(define-public (apply-for-loan (amount uint) (term-blocks uint))
  (let (
    (caller tx-sender)
    (member-data (unwrap! (map-get? members caller) err-not-member))
    (required-collateral (calculate-required-collateral amount))
    (available (get available-balance member-data))
    (new-loan-id (+ (var-get loan-id-nonce) u1))
    (current-block stacks-block-height)
  )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (get is-active member-data) err-not-authorized)
    (asserts! (<= term-blocks max-loan-term) err-invalid-amount)
    (asserts! (>= available required-collateral) err-insufficient-collateral)
    
    ;; Lock collateral
    (map-set members caller (merge member-data {
      available-balance: (- available required-collateral),
      collateral-locked: (+ (get collateral-locked member-data) required-collateral)
    }))
    
    ;; Create loan record
    (map-set loans new-loan-id {
      borrower: caller,
      amount: amount,
      collateral: required-collateral,
      interest-rate: annual-interest-rate,
      term-blocks: term-blocks,
      amount-repaid: u0,
      start-block: u0,
      due-block: u0,
      status: "pending",
      approval-votes: u0,
      rejection-votes: u0,
      total-votes: u0
    })
    
    (var-set loan-id-nonce new-loan-id)
    
    (ok new-loan-id)
  )
)

;; Vote on loan application
(define-public (vote-on-loan (loan-id uint) (approve bool))
  (let (
    (caller tx-sender)
    (member-data (unwrap! (map-get? members caller) err-not-member))
    (loan-data (unwrap! (map-get? loans loan-id) err-loan-not-found))
    (current-block stacks-block-height)
  )
    (asserts! (get is-active member-data) err-not-authorized)
    (asserts! (is-eq (get status loan-data) "pending") err-invalid-loan-status)
    (asserts! (not (has-voted-on-loan loan-id caller)) err-already-voted)
    
    ;; Record vote
    (map-set loan-votes { loan-id: loan-id, voter: caller } {
      vote: approve,
      vote-block: current-block
    })
    
    ;; Update loan vote counts
    (map-set loans loan-id (merge loan-data {
      approval-votes: (if approve (+ (get approval-votes loan-data) u1) (get approval-votes loan-data)),
      rejection-votes: (if approve (get rejection-votes loan-data) (+ (get rejection-votes loan-data) u1)),
      total-votes: (+ (get total-votes loan-data) u1)
    }))
    
    (ok true)
  )
)

;; Finalize loan voting and disburse if approved
(define-public (finalize-loan (loan-id uint))
  (let (
    (loan-data (unwrap! (map-get? loans loan-id) err-loan-not-found))
    (total-members-count (var-get total-members))
    (quorum-required (/ (* total-members-count quorum-percentage) u100))
    (approval-percentage (if (> (get total-votes loan-data) u0)
                           (/ (* (get approval-votes loan-data) u100) (get total-votes loan-data))
                           u0))
    (current-block stacks-block-height)
    (borrower (get borrower loan-data))
    (loan-amount (get amount loan-data))
  )
    (asserts! (is-eq (get status loan-data) "pending") err-invalid-loan-status)
    (asserts! (>= (get total-votes loan-data) quorum-required) err-quorum-not-met)
    
    (if (>= approval-percentage loan-approval-threshold)
      (begin
        ;; Loan approved - disburse funds
        (try! (as-contract (stx-transfer? loan-amount tx-sender borrower)))
        
        (map-set loans loan-id (merge loan-data {
          status: "active",
          start-block: current-block,
          due-block: (+ current-block (get term-blocks loan-data))
        }))
        
        ;; Update member totals
        (let ((member-data (unwrap! (map-get? members borrower) err-not-member)))
          (map-set members borrower (merge member-data {
            total-borrowed: (+ (get total-borrowed member-data) loan-amount)
          }))
        )
        
        (var-set total-loans-issued (+ (var-get total-loans-issued) loan-amount))
        (var-set treasury-reserve (- (var-get treasury-reserve) loan-amount))
        
        (ok true)
      )
      (begin
        ;; Loan rejected - release collateral
        (let ((member-data (unwrap! (map-get? members borrower) err-not-member)))
          (map-set members borrower (merge member-data {
            available-balance: (+ (get available-balance member-data) (get collateral loan-data)),
            collateral-locked: (- (get collateral-locked member-data) (get collateral loan-data))
          }))
        )
        
        (map-set loans loan-id (merge loan-data {
          status: "rejected"
        }))
        
        (ok false)
      )
    )
  )
)

;; Repay loan
(define-public (repay-loan (loan-id uint) (amount uint))
  (let (
    (caller tx-sender)
    (loan-data (unwrap! (map-get? loans loan-id) err-loan-not-found))
    (member-data (unwrap! (map-get? members caller) err-not-member))
    (borrower (get borrower loan-data))
    (loan-amount (get amount loan-data))
    (amount-repaid (get amount-repaid loan-data))
    (remaining-balance (- loan-amount amount-repaid))
  )
    (asserts! (is-eq caller borrower) err-not-authorized)
    (asserts! (is-eq (get status loan-data) "active") err-invalid-loan-status)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (<= amount remaining-balance) err-repayment-exceeded)
    
    ;; Transfer repayment to contract
    (try! (stx-transfer? amount caller (as-contract tx-sender)))
    
    ;; Update loan
    (let ((new-amount-repaid (+ amount-repaid amount)))
      (if (is-eq new-amount-repaid loan-amount)
        (begin
          ;; Loan fully repaid - release collateral
          (map-set loans loan-id (merge loan-data {
            amount-repaid: new-amount-repaid,
            status: "repaid"
          }))
          
          (map-set members caller (merge member-data {
            available-balance: (+ (get available-balance member-data) (get collateral loan-data)),
            collateral-locked: (- (get collateral-locked member-data) (get collateral loan-data)),
            total-repaid: (+ (get total-repaid member-data) amount)
          }))
        )
        (begin
          ;; Partial repayment
          (map-set loans loan-id (merge loan-data {
            amount-repaid: new-amount-repaid
          }))
          
          (map-set members caller (merge member-data {
            total-repaid: (+ (get total-repaid member-data) amount)
          }))
        )
      )
    )
    
    (var-set treasury-reserve (+ (var-get treasury-reserve) amount))
    
    (ok true)
  )
)

;; Claim accrued interest
(define-public (claim-interest)
  (let (
    (caller tx-sender)
    (member-data (unwrap! (map-get? members caller) err-not-member))
    (accrued (get-accrued-interest caller))
    (current-block stacks-block-height)
  )
    (asserts! (get is-active member-data) err-not-authorized)
    (asserts! (> accrued u0) err-invalid-amount)
    
    ;; Update interest claim block
    (map-set members caller (merge member-data {
      last-interest-claim: current-block,
      available-balance: (+ (get available-balance member-data) accrued)
    }))
    
    (var-set accumulated-interest (+ (var-get accumulated-interest) accrued))
    
    (ok accrued)
  )
)

;; Create governance proposal
(define-public (create-proposal (title (string-ascii 50)) (description (string-ascii 200)) (parameter (string-ascii 30)) (new-value uint))
  (let (
    (caller tx-sender)
    (member-data (unwrap! (map-get? members caller) err-not-member))
    (new-proposal-id (+ (var-get proposal-id-nonce) u1))
    (current-block stacks-block-height)
    (voting-period u1008) ;; ~1 week
  )
    (asserts! (get is-active member-data) err-not-authorized)
    
    (map-set proposals new-proposal-id {
      proposer: caller,
      title: title,
      description: description,
      parameter-to-change: parameter,
      new-value: new-value,
      yes-votes: u0,
      no-votes: u0,
      total-votes: u0,
      start-block: current-block,
      end-block: (+ current-block voting-period),
      executed: false,
      passed: false
    })
    
    (var-set proposal-id-nonce new-proposal-id)
    
    (ok new-proposal-id)
  )
)

;; Vote on governance proposal
(define-public (vote-on-proposal (proposal-id uint) (vote-yes bool))
  (let (
    (caller tx-sender)
    (member-data (unwrap! (map-get? members caller) err-not-member))
    (proposal-data (unwrap! (map-get? proposals proposal-id) err-proposal-not-found))
    (current-block stacks-block-height)
  )
    (asserts! (get is-active member-data) err-not-authorized)
    (asserts! (<= current-block (get end-block proposal-data)) err-voting-ended)
    (asserts! (not (has-voted-on-proposal proposal-id caller)) err-already-voted)
    
    ;; Record vote
    (map-set proposal-votes { proposal-id: proposal-id, voter: caller } {
      vote: vote-yes
    })
    
    ;; Update proposal vote counts
    (map-set proposals proposal-id (merge proposal-data {
      yes-votes: (if vote-yes (+ (get yes-votes proposal-data) u1) (get yes-votes proposal-data)),
      no-votes: (if vote-yes (get no-votes proposal-data) (+ (get no-votes proposal-data) u1)),
      total-votes: (+ (get total-votes proposal-data) u1)
    }))
    
    (ok true)
  )
)

;; Execute approved proposal
(define-public (execute-proposal (proposal-id uint))
  (let (
    (proposal-data (unwrap! (map-get? proposals proposal-id) err-proposal-not-found))
    (current-block stacks-block-height)
    (total-members-count (var-get total-members))
    (quorum-required (/ (* total-members-count quorum-percentage) u100))
    (approval-percentage (if (> (get total-votes proposal-data) u0)
                           (/ (* (get yes-votes proposal-data) u100) (get total-votes proposal-data))
                           u0))
  )
    (asserts! (> current-block (get end-block proposal-data)) err-voting-active)
    (asserts! (not (get executed proposal-data)) err-not-authorized)
    (asserts! (>= (get total-votes proposal-data) quorum-required) err-quorum-not-met)
    
    (let ((passed (>= approval-percentage loan-approval-threshold)))
      (map-set proposals proposal-id (merge proposal-data {
        executed: true,
        passed: passed
      }))
      
      (ok passed)
    )
  )
)

;; title: credit-union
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

