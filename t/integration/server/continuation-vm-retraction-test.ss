;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Actor-Fanout & Fail-Closed Regression Suite for:
;;;   1. Linearizable `%publish-retract-log!` & `registry-retracts-since`
;;;      (closes publish-before-log & concurrent out-of-order early-stop races,
;;;       `ContinuationEpochHeaderSafety.lean` Thm 9).
;;;   2. Bounded `+RETRACT-LOG-CAP+` ring-log overflow fail-closed widening.
;;;   3. Inter-wave `vm-drain-registry-retractions!` bridging live `fact-store`
;;;      retractions & `supersedes` into multi-branch surgical `p_min` rewinds,
;;;      QSA 4-token block demotion, `<think>` `tool-commit-floor` escalation,
;;;      suffix read-demand trimming, and sibling immunity.

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/continuation/features/demand-ascent/engine
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/continuation-vm-branches)

(export continuation-vm-retraction-test)

(def (%mk-test-branch (idx : :fixnum) (pos : :fixnum) (rewinds : :fixnum := 0))
  (make-vm-branch idx 1 #f #f #f #f 'active 'length pos 1 -1 0 0 -1 '() '() "" 0
                  rewinds 1 0 0 0 (make-atomic-fxbox 0) #f 0.0 "" #f 0.0 0
                  (vector '#s32() 0 0) 0
                  (qsa-rewind-complete-blocks pos)
                  (qsa-rewind-tail-tokens pos)
                  #f))

(def continuation-vm-retraction-test
  (test-suite "Linearizable Retraction Log & Inter-Wave VM Retraction Drain"

    ;; ------------------------------------------------------------------------
    ;; Case 1: Fast path, exact (since-kt, cur-kt] slicing & cap overflow boundary
    ;; ------------------------------------------------------------------------
    (test-case "registry-retracts-since exact slicing, dedup & cap overflow boundary"
      (let ((reg (make-parked-continuation-registry)))
        (let-values (((k0 ks0 ov0) (registry-retracts-since reg 0)))
          (check k0 => 0)
          (check ks0 => '())
          (check ov0 => #f))
        (registry-invalidate-facts! reg '("F-A" "F-B"))
        (registry-invalidate-facts! reg '("F-B" "F-C"))
        (let-values (((k1 ks1 ov1) (registry-retracts-since reg 0)))
          (check k1 => 2)
          (check ov1 => #f)
          (check (length ks1) => 3)
          (check (and (member "F-A" ks1) (member "F-B" ks1) (member "F-C" ks1) #t) => #t))
        ;; Pre-capture immunity: `since-kt = 1` sees only `kt = 2` (`F-B`, `F-C`), not `F-A`.
        (let-values (((k2 ks2 ov2) (registry-retracts-since reg 1)))
          (check k2 => 2)
          (check ov2 => #f)
          (check (member "F-A" ks2) => #f)
          (check (and (member "F-B" ks2) (member "F-C" ks2) #t) => #t))
        ;; Exact `+RETRACT-LOG-CAP+` boundary (256 total -> no overflow; 257th -> overflow!).
        (let lp ((i 3))
          (when (fx<= i +RETRACT-LOG-CAP+)
            (registry-invalidate-facts! reg (list (string-append "F-" (number->string i))))
            (lp (fx+ i 1))))
        (let-values (((kf ksf ovf) (registry-retracts-since reg 0)))
          (check kf => +RETRACT-LOG-CAP+)
          (check ovf => #f)
          (check (and (member "F-A" ksf) #t) => #t))
        ;; One more retraction pushes `kt = 1` out of the ring log -> MUST report `overflowed? = #t`!
        (registry-invalidate-facts! reg '("F-OVER"))
        (let-values (((ko _kso ovo) (registry-retracts-since reg 0)))
          (check ko => (fx+ +RETRACT-LOG-CAP+ 1))
          (check ovo => #t))
        ;; `since-kt = 1` still fits inside the last `256` events (`2..257`) -> `overflowed? = #f`!
        (let-values (((ko1 _kso1 ovo1) (registry-retracts-since reg 1)))
          (check ko1 => (fx+ +RETRACT-LOG-CAP+ 1))
          (check ovo1 => #f))
        ;; Late `registry-register!` catch-up fails closed on overflow for readers, not pure frames.
        (let ((dirty-read? #f)
              (dirty-pure? #f)
              (dm-read (make-frame-demand-descriptor '("UNRELATED") #f 0 0 0 "" 1 '() '(("UNRELATED" . 1))))
              (dm-pure (make-frame-demand-descriptor '() #f 0 0 0 "" 1 '() '())))
          (registry-register! reg 'late-read 1 dm-read
            (lambda () 0) (lambda () (set! dirty-read? #t) #t) (lambda () #t) 0 3 0)
          (registry-register! reg 'late-pure 1 dm-pure
            (lambda () 0) (lambda () (set! dirty-pure? #t) #t) (lambda () #t) 0 3 0)
          (check dirty-read? => #t)
          (check dirty-pure? => #f))))

    ;; ------------------------------------------------------------------------
    ;; Case 2: 8-thread Actor-Fanout publisher/reader race (zero lost retractions)
    ;; ------------------------------------------------------------------------
    (test-case "Actor-Fanout 8-thread concurrent retraction publish/read loses zero events"
      (let* ((reg        (make-parked-continuation-registry))
             (n-pubs     4)
             (per-pub    40) ;; 160 < 256 (`+RETRACT-LOG-CAP+`) -> zero overflow expected
             (total-ev   (fx* n-pubs per-pub))
             (done-pubs  (make-atomic-fxbox 0))
             (pub-ths
              (let lp ((p 0) (acc '()))
                (if (fx>= p n-pubs)
                  acc
                  (lp (fx+ p 1)
                      (cons (spawn
                              (lambda ()
                                (let ilp ((j 0))
                                  (when (fx< j per-pub)
                                    (registry-invalidate-facts!
                                      reg
                                      (list (string-append "P" (number->string p) "-" (number->string j))))
                                    (ilp (fx+ j 1))))
                                (atomic-fxbox-fetch-add! done-pubs 1 (memory-order release))))
                            acc)))))
             (rd-ths
              (let lp ((r 0) (acc '()))
                (if (fx>= r 4)
                  acc
                  (lp (fx+ r 1)
                      (cons (spawn
                              (lambda ()
                                (let ((seen (make-hash-table))
                                      (kt 0)
                                      (any-ov? #f))
                                  (let rlp ()
                                    (let-values (((nkt ks ov?) (registry-retracts-since reg kt)))
                                      (when ov? (set! any-ov? #t))
                                      (for-each (lambda (k) (hash-put! seen k #t)) ks)
                                      (set! kt nkt))
                                    (if (and (fx= (atomic-fxbox-ref done-pubs (memory-order acquire)) n-pubs)
                                             (fx= kt total-ev))
                                      (vector kt (hash-length seen) any-ov?)
                                      (begin (thread-yield!) (rlp)))))))
                            acc))))))
        (for-each thread-join! pub-ths)
        (check (registry-kt-epoch reg) => total-ev)
        (for-each
          (lambda (th)
            (let ((res (thread-join! th)))
              (check (vector-ref res 0) => total-ev)
              (check (vector-ref res 1) => total-ev)
              (check (vector-ref res 2) => #f)))
          rd-ths)))

    ;; ------------------------------------------------------------------------
    ;; Case 3: End-to-end fact-store TMS retraction -> inter-wave VM drain
    ;; ------------------------------------------------------------------------
    (test-case "End-to-end fact-store retraction drains multi-branch VM surgically"
      (reset-continuation-vm-metrics!)
      (let* ((fs  (create-fact-store))
             (reg (make-parked-continuation-registry))
             (b0  (%mk-test-branch 0 12 0)) ;; affected at earliest pos=6 (also pos=9, prefix=2, suffix=10)
             (b1  (%mk-test-branch 1 12 0)) ;; immune sibling
             (b2  (%mk-test-branch 2 12 0)) ;; buffered `<think>` tool floor=4 > p_min=2 -> escalate!
             (b3  (%mk-test-branch 3 12 3)) ;; max-rewinds=3 exhausted
             (b4  (%mk-test-branch 4 12 0)) ;; pure token-only (`demand = #f`)
             (b5  (%mk-test-branch 5 12 0)) ;; opaque frame -> conservative rewind to 0
             (brs (list b0 b1 b2 b3 b4 b5)))
        (fact-store-upsert! fs "VM-BASE" #t 100 "base")
        (fact-store-upsert! fs "VM-DERIVED" #t 100 "derived" #f #f #f #f #f #f #f '("VM-BASE"))
        ;; Snapshot `seen-kt` right after baseline facts, before retraction.
        (let ((seen-kt (registry-kt-epoch reg)))
          (vm-branch-record-fact-read! b0 "VM-PREFIX" 2)
          (vm-branch-record-fact-read! b0 "VM-DERIVED" 9)
          (vm-branch-record-fact-read! b0 "VM-DERIVED" 6) ;; earlier read lowers p_min to 6!
          (vm-branch-record-fact-read! b0 "VM-SUFFIX" 10)
          (vm-branch-record-fact-read! b1 "VM-SAFE" 3)
          (vm-commit-buffered-tool-effect! b2 void 4)
          (vm-branch-record-fact-read! b2 "VM-DERIVED" 2)
          (vm-branch-record-fact-read! b3 "VM-DERIVED" 5)
          (vm-branch-mark-opaque! b5)
          ;; Quiet drain is a zero-work no-op.
          (let-values (((k0 rw0 esc0 imm0 d0)
                        (vm-drain-registry-retractions! #f brs #f 3 'paged-kv "qwen4" 0.0 reg seen-kt #t)))
            (check k0 => seen-kt) (check rw0 => 0) (check esc0 => 0) (check imm0 => 0) (check d0 => '()))
          ;; Trigger live `fact-store` retraction + JSON bridge into `reg`.
          (let* ((resp (fact-store-upsert! fs "VM-BASE" #f #f #f))
                 (ci   (invalidate-continuations-from-fact-response! reg "VM-BASE" resp #f #f #f)))
            (check (hash-table? ci) => #t))
          (let-values (((k1 rw1 esc1 imm1 _decs)
                        (vm-drain-registry-retractions! #f brs #f 3 'paged-kv "qwen4" 0.0 reg seen-kt #t)))
            (check (fx> k1 seen-kt) => #t)
            (check rw1 => 2)  ;; b0 + b5
            (check esc1 => 1) ;; b2 (`tool-commit-floor=4 > p_min=2`, `sse=0`)
            (check imm1 => 1) ;; b1
            ;; b0: rewound to p_min=6 -> QSA (1 block, 2 tail); suffix pos=10 trimmed, prefix pos=2 kept!
            (check (vm-branch-pos b0) => 6)
            (check (vm-branch-qsa-complete-blocks b0) => 1)
            (check (vm-branch-qsa-tail-tokens b0) => 2)
            (check (vm-branch-rewinds-used b0) => 1)
            (let ((rs0 (frame-demand-descriptor-read-set (vm-branch-demand b0))))
              (check (and (member (canon-fact-id "VM-PREFIX") rs0) #t) => #t)
              (check (member (canon-fact-id "VM-SUFFIX") rs0) => #f))
            ;; b1 (immune) & b4 (token-only) completely undisturbed!
            (check (vm-branch-status b1) => 'active)
            (check (vm-branch-pos b1) => 12)
            (check (vm-branch-status b4) => 'active)
            (check (vm-branch-pos b4) => 12)
            ;; b2 escalated without losing buffered `<think>` tool floor (`committed-out-pos=0`).
            (check (vm-branch-status b2) => 'unresolved)
            (check (vm-branch-committed-out-pos b2) => 0)
            (check (vm-branch-tool-commit-floor b2) => 4)
            ;; b3 exhausted at `rewinds-used = 3 == max-rewinds`.
            (check (vm-branch-status b3) => 'exhausted)
            ;; b5 opaque rewound conservatively to 0.
            (check (vm-branch-pos b5) => 0)
            ;; Telemetry counters match!
            (let ((m (continuation-vm-metrics)))
              (check (hash-ref m "fact_retraction_rewinds") => 2)
              (check (hash-ref m "fact_retraction_escalations") => 1))
            ;; Subsequent drain at `k1` is a zero-work no-op.
            (let-values (((k2 rw2 esc2 _i2 d2)
                          (vm-drain-registry-retractions! #f brs #f 3 'paged-kv "qwen4" 0.0 reg k1 #t)))
              (check k2 => k1) (check rw2 => 0) (check esc2 => 0) (check d2 => '()))))))

    ;; ------------------------------------------------------------------------
    ;; Case 4: Ring-log overflow fails closed on demand-bearing branches only
    ;; ------------------------------------------------------------------------
    (test-case "vm-drain-registry-retractions! fails closed on bounded log overflow"
      (reset-continuation-vm-metrics!)
      (let* ((reg    (make-parked-continuation-registry))
             (b-dep  (%mk-test-branch 0 9 0))
             (b-pure (%mk-test-branch 1 9 0))
             (brs    (list b-dep b-pure)))
        (vm-branch-record-fact-read! b-dep "NEVER-RETRACTED" 7)
        (let lp ((i 0))
          (when (fx< i (fx+ +RETRACT-LOG-CAP+ 5))
            (registry-invalidate-facts! reg (list (string-append "NOISE-" (number->string i))))
            (lp (fx+ i 1))))
        (let-values (((k1 rw1 esc1 _imm _decs)
                      (vm-drain-registry-retractions! #f brs #f 3 'paged-kv "qwen4" 0.0 reg 0 #t)))
          (check k1 => (fx+ +RETRACT-LOG-CAP+ 5))
          (check rw1 => 1)
          (check esc1 => 0)
          (check (vm-branch-pos b-dep) => 0)
          (check (vm-branch-pos b-pure) => 9)
          (check (hash-ref (continuation-vm-metrics) "fact_retraction_log_overflows") => 1))))))
