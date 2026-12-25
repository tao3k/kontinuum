;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Oracle for `credit-stock.ss`
;;; (4D Conserved Credit Ledger, COLD-HIBERNATED Offload, Delta-KV & TimeoutHomeTakeover).

(import :std/test
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/concurrency/credit-stock)

(export credit-stock-pure-pbt-test)

(def credit-stock-pure-pbt-test
  (test-suite "credit-stock-pure-pbt"

    (test-case "stock-4d-algebra-and-conversions"
      (let ((a (make-stock-4d 100 50 4 16))
            (b (make-stock-4d 40 20 2 8))
            (tot (make-stock-4d 140 70 6 24)))
        (check (stock-4d-equal? (stock-4d-add a b) tot) => #t)
        (check (stock-4d-equal? (stock-4d-debit tot b) a) => #t)
        (check (stock-4d-fits? b a) => #t)
        (check (stock-4d-fits? a a) => #t)
        (check (stock-4d-fits? tot a) => #f)
        (check (stock-4d-fits? (make-stock-4d -1 0 0 0) a) => #f)
        (check (stock-4d-conserved? tot a b) => #t)
        (check (stock-4d-conserved? tot a (make-stock-4d 40 20 2 9)) => #f)
        (check (stock-4d-conserved? tot (make-stock-4d -1 50 4 16) (make-stock-4d 141 20 2 8)) => #f)
        ;; Conversions
        (check (stock-4d-equal? (alist->stock-4d a) a) => #t)
        (check (stock-4d-equal? (alist->stock-4d '(100 50 4 16)) a) => #t)
        (check (stock-4d-equal? (alist->stock-4d (stock-4d->alist a)) a) => #t)
        (check (stock-4d-equal? (alist->stock-4d 'bad) stock-4d-zero) => #t)
        (check (with-catch (lambda (_e) 'neg-err)
                           (lambda () (alist->stock-4d '(-1 0 0 0)) 'ok))
               => 'neg-err)))

    (test-case "credit-ledger-conservation-hibernation-rehydrate-and-double-release"
      (let ((lg (new-credit-ledger 8))
            (cap (make-stock-4d 200 100 4 32)))
        (check (credit-ledger-has-node? lg "n1") => #f)
        (check (credit-ledger-node-conserved? lg "n1") => #t)
        (check (credit-ledger-set-capacity! lg "n1" cap) => #t)
        (check (credit-ledger-has-node? lg "n1") => #t)
        ;; Unknown node acquire fails
        (let-values (((bad _t) (credit-lease-acquire! lg "missing" "r0" (make-stock-4d 1 1 1 1))))
          (check bad => #f))
        ;; Acquire two lower-priority hibernatable leases (wire real QSBR continuation-registry pin onto l2!)
        (let* ((reg   (make-parked-continuation-registry))
               (desc  (make-frame-demand-descriptor '(fact-k1) #f 0 0 0 "d" 1 '() '()))
               (entry (registry-register! reg 'b-l2 3 desc
                                          (lambda () 0) (lambda _ (void)) (lambda _ (void))))
               (cid   (parked-cont-entry-id entry)))
          (let-values (((pin0 ep0) (registry-entry-pin-info reg cid)))
            (check pin0 => #t)
            (check ep0 => 3))
          (let-values (((l1 _t1) (credit-lease-acquire! lg "n1" "r1" (make-stock-4d 30 40 1 10)
                                                        priority: 5 hibernatable?: #t))
                       ((l2 _t2) (credit-lease-acquire! lg "n1" "r2" (make-stock-4d 30 40 1 10)
                                                        priority: 1 hibernatable?: #t
                                                        cont-id: cid reg: reg))
                       ((l3 _t3) (credit-lease-acquire! lg "n1" "r3" (make-stock-4d 20 10 1 4)
                                                        priority: 10 hibernatable?: #f)))
          (check (credit-lease-state l1) => +LEASE-ACTIVE+)
          (check (credit-ledger-all-conserved? lg) => #t)
          ;; Shrinking capacity below leased fails, above leased succeeds
          (check (credit-ledger-set-capacity! lg "n1" (make-stock-4d 50 50 1 10)) => #f)
          (check (credit-ledger-set-capacity! lg "n1" cap) => #t)
          ;; Acquire with auto-hibernate? = #f fails when free deviceMB (10) < need (45)
          (let-values (((no-hib _th) (credit-lease-acquire! lg "n1" "r-no" (make-stock-4d 10 45 1 8)
                                                            priority: 20 auto-hibernate?: #f)))
            (check no-hib => #f))
          ;; Impossible oversized request MUST NOT hibernate any victims!
          (let-values (((ov _tov) (credit-lease-acquire! lg "n1" "r-ov" (make-stock-4d 10 500 1 8)
                                                         priority: 99 auto-hibernate?: #t)))
            (check ov => #f)
            (check (credit-lease-state l1) => +LEASE-ACTIVE+)
            (check (credit-lease-state l2) => +LEASE-ACTIVE+))
          ;; High-priority request hibernates lowest priority (l2 prio=1) FIRST and detaches QSBR pin!
          (let-values (((l4 victims) (credit-lease-acquire! lg "n1" "r4" (make-stock-4d 10 45 1 8)
                                                            priority: 20 auto-hibernate?: #t)))
            (check (credit-lease? l4) => #t)
            (check victims => (list (credit-lease-ticket-id l2)))
            (check (credit-lease-state l2) => +LEASE-HIBERNATED+)
            (check (credit-lease-state l1) => +LEASE-ACTIVE+)
            (check (credit-ledger-all-conserved? lg) => #t)
            ;; QSBR epoch pin MUST be detached while hibernated (kills mut-fxge-to-fxlt-L256)!
            (let-values (((pin-hib _ep-hib) (registry-entry-pin-info reg cid)))
              (check pin-hib => #f))
            ;; Rehydrate fails while deviceMB free (5) < l2 deviceMB (40)
            (check (credit-lease-rehydrate! lg l2 7) => #f)
            ;; Release l4 frees 45 deviceMB -> rehydrate l2 now succeeds and reattaches QSBR pin!
            (check (credit-lease-release! lg l4) => #t)
            ;; Duplicate release blocked (strict no-op)
            (check (credit-lease-release! lg l4) => #f)
            (check (credit-ledger-all-conserved? lg) => #t)
            (check (credit-lease-rehydrate! lg l2 8) => #t)
            (check (credit-lease-state l2) => +LEASE-ACTIVE+)
            ;; QSBR epoch pin MUST be reattached at epoch 8 (kills mut-fxge-to-fxlt-L365)!
            (let-values (((pin-reh ep-reh) (registry-entry-pin-info reg cid)))
              (check pin-reh => #t)
              (check ep-reh => 8))
            ;; Explicit credit-plan-hibernation! on unknown node & live node
            (let-values (((uok? _ut) (credit-plan-hibernation! lg "nope" (make-stock-4d 1 1 1 1) 50))
                         ((pok? ptids) (credit-plan-hibernation! lg "n1" (make-stock-4d 10 45 1 8) 50)))
              (check uok? => #f)
              (check pok? => #t)
              (check (pair? ptids) => #t)
              ;; Releasing a hibernated lease frees host-remainder only and preserves conservation
              (check (credit-lease-release! lg l2) => #t)
              (check (credit-lease-state l2) => +LEASE-RELEASED+)
              (check (credit-lease-release! lg l1) => #t)
              (check (credit-lease-release! lg l3) => #t)
              (check (stock-4d-equal? (credit-ledger-node-free lg "n1") cap) => #t)
              (check (stock-4d-equal? (credit-ledger-node-leased lg "n1") stock-4d-zero) => #t)
              (check (credit-ledger-all-conserved? lg) => #t)
              (let ((st (credit-ledger-stats lg)))
                (check (cdr (assq 'all-conserved st)) => #t)
                (check (cdr (assq 'node-count st)) => 1)
                (check (fx>= (cdr (assq 'total-hibernations st)) 2) => #t))))))))

    (test-case "delta-kv-planner-and-compact-descriptor"
      ;; Empty source -> 0.0 transfer ratio
      (let ((p0 (compute-delta-kv-plan '() '("h1") 4096)))
        (check (delta-kv-plan-total-src-blocks p0) => 0)
        (check (delta-kv-plan-missing-count p0) => 0)
        (check (fl= (delta-kv-plan-transfer-ratio p0) 0.0) => #t))
      ;; Partial warm hit preserves order & exact byte accounting
      (let* ((p (compute-delta-kv-plan '("b1" "b2" "b3" "b4") '("b2" "b4" "extra") 1000))
             (al (delta-kv-plan->alist p)))
        (check (delta-kv-plan-total-src-blocks p) => 4)
        (check (delta-kv-plan-warm-hit-blocks p) => 2)
        (check (delta-kv-plan-missing-count p) => 2)
        (check (delta-kv-plan-missing-blocks p) => '("b1" "b3"))
        (check (delta-kv-plan-bytes-saved p) => 2000)
        (check (delta-kv-plan-bytes-to-stream p) => 2000)
        (check (fl< (flabs (fl- (delta-kv-plan-transfer-ratio p) 0.5)) 1e-6) => #t)
        (check (cdr (assq 'missing-count al)) => 2))
      ;; Negative bytes-per-block clamped to 0
      (let ((pn (compute-delta-kv-plan '("x") '() -50)))
        (check (delta-kv-plan-bytes-per-block pn) => 0)
        (check (delta-kv-plan-bytes-to-stream pn) => 0))
      ;; Compact PD descriptor
      (let ((pd (make-compact-pd-descriptor "req-1" "node-a" 3 8 999 'audit-0ulp 2 5)))
        (check (cdr (assq 'schema pd)) => 'pd-ckpt-v1)
        (check (cdr (assq 'custody pd)) => 'audit-0ulp)
        (check (cdr (assq 'kt-epoch pd)) => 5)))

    (test-case "timeout-home-takeover-single-winner-and-disconnect-claim"
      (let ((tr (new-takeover-tracker 16)))
        (check (flight-state tr "missing") => -1)
        (check (flight-owner tr "missing") => #f)
        (check (flight-register-waiter! tr "missing" (current-thread)) => #f)
        ;; Register f1 on node-a, then move f1 to node-b (unlinks from node-a!)
        (flight-register! tr "f1" "node-a" 1 '(meta . 1))
        (flight-register! tr "f1" "node-b" 2 '(meta . 2))
        (check (flight-state tr "f1") => +FLIGHT-ACTIVE+)
        (check (flight-owner tr "f1") => "node-b")
        ;; Wrong home node completion blocked
        (check (flight-try-complete! tr "f1" "node-a") => #f)
        ;; Waiter registered on active flight, then completed on node-b
        (check (flight-register-waiter! tr "f1" (current-thread)) => #t)
        (check (flight-try-complete! tr "f1" "node-b") => #t)
        (check (flight-state tr "f1") => +FLIGHT-COMPLETED+)
        ;; Late takeover after completion blocked (zero split-brain)
        (check (flight-try-takeover! tr "f1" "node-b" "node-c" 3) => #f)
        ;; Waiter registered AFTER completion receives immediate notification
        (check (flight-register-waiter! tr "f1" (current-thread)) => #t)
        ;; Register f2 & f3 on node-dead and claim disconnect
        (flight-register! tr "f2" "node-dead" 1 'desc2)
        (flight-register! tr "f3" "node-dead" 1 'desc3)
        (let-values (((claimed skipped)
                      (flight-claim-node-disconnect!
                        tr "node-dead"
                        (lambda (fr) (if (string=? (flight-record-flight-id fr) "f2") "node-live" #f))
                        9)))
          (check (length claimed) => 1)
          (check skipped => 1)
          (check (flight-state tr "f2") => +FLIGHT-TAKEN-OVER+)
          (check (flight-owner tr "f2") => "node-live")
          ;; Late completion from dead node strictly blocked!
          (check (flight-try-complete! tr "f2" "node-dead") => #f)
          ;; Unknown dead node disconnect returns empty
          (let-values (((c0 s0) (flight-claim-node-disconnect! tr "ghost-node" (lambda (_) "x") 10)))
            (check c0 => '())
            (check s0 => 0))
          (let ((st (takeover-tracker-stats tr)))
            (check (cdr (assq 'completed st)) => 1)
            (check (cdr (assq 'taken-over st)) => 1)
            (check (fx>= (cdr (assq 'late-or-duplicate-blocked st)) 3) => #t)))))))
