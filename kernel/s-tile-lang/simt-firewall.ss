;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified SIMT Hardware Physics Firewall & Declarative Kernel Contract Catalog
;;; (`kernel/s-tile-lang/simt-firewall.ss`).
;;;
;;; Shared certification engine backing ALL SIMT hardware backends (`metal`,
;;; `cuda`, `rocm`, `vulkan`) so every GPU backend enforces the exact same
;;; compile-time invariants without duplicating verification logic:
;;;   1. Valid CST parameter & buffer-slot bindings (`c-tree-validate!`)
;;;   2. Strict FP32 `0-ULP` accumulation cleanliness (`c-tree-audit-0ulp-clean?`)
;;;   3. Zero `smem-raw-missing-barrier` shared-memory hazards
;;;   4. Static SRAM bytes `<= backend-sram-tier-cap(sram-tier, physics)`
;;;   5. Static barrier count `<= max-barriers` when bounded
;;;   6. Pattern tags free of backend knowledge-ledger blocks
;;;   7. Declarative catalog verification (`certify-simt-cst-catalog` &
;;;      `assert-simt-cst-catalog-admitted!`) that halts regressions at build/test time.
;;;
;;; Strictly ZERO C/FFI, ZERO `eval`, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .@ .cc)
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/c/audit
        "./receipt-base.ss")

(export
  (struct-out simt-kernel-contract)
  make-simt-kernel-contract-spec
  certify-simt-kernel-cst
  certify-simt-kernel-ast
  certify-simt-cst-catalog
  assert-simt-cst-catalog-admitted!)

(declare (block) (standard-bindings) (extended-bindings))

;; Declarative per-kernel hardware physics contract enforced against lowered CSTs.
(defstruct simt-kernel-contract
  ((id                    : :symbol)
   (sram-tier             : :symbol)
   (tg-threads            : :fixnum)
   (max-barriers          : :t)
   (require-0ulp?         : :boolean)
   (forbid-indirect-core? : :boolean)
   (pattern-tags          : :list))
  id: tao3k/kontinuum/kernel/s-tile-lang#simt-kernel-contract
  transparent: #t
  final: #t)

(def (make-simt-kernel-contract-spec (id : :symbol)
                                     sram-tier: (sram-tier : :symbol := 'dual-tg)
                                     tg-threads: (tg-threads : :fixnum := 256)
                                     max-barriers: (max-barriers #f)
                                     require-0ulp?: (require-0ulp? : :boolean := #t)
                                     forbid-indirect-core?: (forbid-indirect-core? : :boolean := #f)
                                     pattern-tags: (pattern-tags : :list := '()))
  (make-simt-kernel-contract
    id sram-tier tg-threads max-barriers
    require-0ulp? forbid-indirect-core? pattern-tags))

;; Generic SIMT CST hardware physics certification engine parameterized by:
;;   - `backend-sym`: `'metal`, `'cuda`, `'rocm`, `'vulkan`
;;   - `receipt-kind`: receipt symbol (e.g. `'metal-kernel-physics-certification`)
;;   - `physics`: POO hardware physics prototype (`SimtPhysicsBase.` descendant)
;;   - `sram-tier-cap-fn`: `(lambda (tier physics) -> fixnum-bytes)`
;;   - `ledger-blocked-fn`: `(lambda (pattern-sym physics) -> boolean)`
(def (certify-simt-kernel-cst tree
                              backend-sym: (backend-sym : :symbol := 'simt)
                              receipt-kind: (receipt-kind : :symbol := 'simt-kernel-physics-certification)
                              physics: physics
                              sram-tier-cap-fn: sram-tier-cap-fn
                              ledger-blocked-fn: ledger-blocked-fn
                              sram-tier: (sram-tier : :symbol := 'dual-tg)
                              tg-threads: (tg-threads : :fixnum := 256)
                              max-barriers: (max-barriers #f)
                              require-0ulp?: (require-0ulp? : :boolean := #t)
                              forbid-indirect-core?: (forbid-indirect-core? : :boolean := #f)
                              pattern-tags: (pattern-tags : :list := '()))
  (let* ((sram-cap  (sram-tier-cap-fn sram-tier physics))
         (valid?    (c-tree-validate! tree))
         (zero-ulp? (or (not require-0ulp?) (c-tree-audit-0ulp-clean? tree)))
         (rep       (analyze-c-tree-resources tree
                      tg-threads: tg-threads
                      max-sram-bytes: sram-cap
                      require-audit-0ulp?: require-0ulp?
                      forbid-indirect-core?: forbid-indirect-core?))
         (sram-b    (c-tree-resource-report-sram-bytes rep))
         (bars      (c-tree-resource-report-barrier-count rep))
         (hazards   (c-tree-resource-report-smem-hazards rep))
         (led-blks  (let lp ((xs pattern-tags) (acc '()))
                      (if (null? xs)
                        (reverse acc)
                        (let ((tag (car xs)))
                          (lp (cdr xs)
                              (if (ledger-blocked-fn tag physics)
                                (cons (list 'ledger-blocked tag) acc)
                                acc))))))
         (reasons   (append
                      (if valid? '() '(invalid-c-tree))
                      (if zero-ulp? '() '(audit-0ulp-failed))
                      (if (null? hazards) '() (list (cons 'smem-hazards hazards)))
                      (if (fx<= sram-b sram-cap) '()
                        (list (list 'sram-cliff-exceeded sram-b sram-cap sram-tier)))
                      (if (and (fixnum? max-barriers) (fx> bars max-barriers))
                        (list (list 'barrier-budget-exceeded bars max-barriers))
                        '())
                      led-blks))
         (admitted? (null? reasons)))
    (.cc ReceiptBase.
      receipt-kind:  receipt-kind
      backend-sym:   backend-sym
      profile-id:    (.@ physics profile-id)
      sram-tier:     sram-tier
      sram-cap:      sram-cap
      sram-bytes:    sram-b
      barrier-count: bars
      zero-ulp-ok?:  zero-ulp?
      smem-hazards:  hazards
      admitted?:     admitted?
      reasons:       reasons)))

(def (certify-simt-kernel-ast ast
                              lowering: lowering
                              backend-sym: (backend-sym : :symbol := 'simt)
                              receipt-kind: (receipt-kind : :symbol := 'simt-kernel-physics-certification)
                              physics: physics
                              sram-tier-cap-fn: sram-tier-cap-fn
                              ledger-blocked-fn: ledger-blocked-fn
                              sram-tier: (sram-tier : :symbol := 'dual-tg)
                              tg-threads: (tg-threads : :fixnum := 256)
                              max-barriers: (max-barriers #f)
                              require-0ulp?: (require-0ulp? : :boolean := #t)
                              forbid-indirect-core?: (forbid-indirect-core? : :boolean := #f)
                              pattern-tags: (pattern-tags : :list := '()))
  (let* ((bid  (.@ lowering backend-id))
         (tree (tile-kernel-ast->c-tree bid ast)))
    (certify-simt-kernel-cst tree
      backend-sym: backend-sym
      receipt-kind: receipt-kind
      physics: physics
      sram-tier-cap-fn: sram-tier-cap-fn
      ledger-blocked-fn: ledger-blocked-fn
      sram-tier: sram-tier
      tg-threads: tg-threads
      max-barriers: max-barriers
      require-0ulp?: require-0ulp?
      forbid-indirect-core?: forbid-indirect-core?
      pattern-tags: pattern-tags)))

;; Batch-certify a catalog of `(cons simt-kernel-contract cst-tree)` entries
;; using any backend-specific `certify-cst-fn` (e.g. `certify-metal-kernel-cst`
;; or `certify-cuda-kernel-cst`). Returns a `ReceiptBase.` summary receipt.
(def (certify-simt-cst-catalog entries certify-cst-fn physics)
  (let lp ((xs entries) (receipts '()) (failures '()) (checked 0))
    (if (null? xs)
      (.cc ReceiptBase.
        receipt-kind:  'simt-cst-catalog-certification
        profile-id:    (.@ physics profile-id)
        checked-count: checked
        failure-count: (length failures)
        admitted?:     (null? failures)
        failures:      (reverse failures)
        receipts:      (reverse receipts))
      (let* ((entry (car xs))
             (ctr   (car entry))
             (tree  (cdr entry))
             (cid   (simt-kernel-contract-id ctr))
             (rec   (certify-cst-fn tree
                      physics: physics
                      sram-tier: (simt-kernel-contract-sram-tier ctr)
                      tg-threads: (simt-kernel-contract-tg-threads ctr)
                      max-barriers: (simt-kernel-contract-max-barriers ctr)
                      require-0ulp?: (simt-kernel-contract-require-0ulp? ctr)
                      forbid-indirect-core?: (simt-kernel-contract-forbid-indirect-core? ctr)
                      pattern-tags: (simt-kernel-contract-pattern-tags ctr)))
             (ok?   (.@ rec admitted?)))
        (lp (cdr xs)
            (cons (cons cid rec) receipts)
            (if ok? failures (cons (list cid (.@ rec reasons)) failures))
            (fx+ checked 1))))))

(def (assert-simt-cst-catalog-admitted! entries certify-cst-fn physics)
  (let ((summary (certify-simt-cst-catalog entries certify-cst-fn physics)))
    (unless (.@ summary admitted?)
      (error "SIMT CST catalog physics firewall rejected regression(s)"
             (.@ summary profile-id)
             (.@ summary failures)))
    summary))
