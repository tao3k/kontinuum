;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Fixture:
;;; Causal IR Kernel, Think-Stream Co-Processor, M-Cone Hole Actor Supervisor,
;;; Proof-Carrying Merkle Ledger, Unified EMMU Serving Firewall, and Turn-Span
;;; SSE/Drafter Isolation (`REQ-DELC-23`, `RT-52..RT-57`).

(import :std/test
        :std/io
        :std/interface
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/reasoning/temporal-causality/think-stream
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/effects
        :tao3k/kontinuum/std/lease/objects
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/actor
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/proof-ledger
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        :tao3k/kontinuum/server/http-plane/features/turn-span-compiler/compiler
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/effects
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops fnv32-string))

(export causal-ir-think-mcone-proof-serving-span-test)

(defstruct fixture-mem-writer
  (chunks-box)
  final: #t)

(implement Writer fixture-mem-writer
  (write
    (lambda (self u8v start end)
      (set-box! (fixture-mem-writer-chunks-box self)
                (cons (subu8vector u8v start end)
                      (unbox (fixture-mem-writer-chunks-box self))))
      (fx- end start)))
  (close
    (lambda (_self) (void))))

(def (%make-mem-bw)
  (let* ((cb (box '()))
         (bw (open-buffered-writer (Writer (make-fixture-mem-writer cb)) 4096)))
    (values bw cb)))

(def (%mem-bw-total-bytes cb)
  (let lp ((xs (unbox cb)) (acc 0))
    (if (null? xs) acc (lp (cdr xs) (fx+ acc (u8vector-length (car xs)))))))

(def causal-ir-think-mcone-proof-serving-span-test
  (test-suite "Adversarial Fixture: Causal IR, Think-Stream, M-Cone, Proof Ledger, Serving Firewall & Turn-Span (REQ-DELC-23)"

    (test-case "RT-52: Causal IR tombstone immunity, empty-premise rejection, finite resources & fail-closed lifter patch"
      (let ((w (create-causal-world)))
        ;; Assert rank-3 'false tombstone on [0, 100) and rank-3 premise 'true on [0, 100)
        (check (causal-world-assert-fact! w 'node-a 'ready 'true 0 100 'system-telemetry 'probe) => 'admitted)
        (check (causal-world-assert-fact! w 'node-b 'safe 'false 0 100 'system-telemetry 'tombstone) => 'admitted)
        ;; Derivation rule whose premise holds MUST NOT override rank-3 'false tombstone!
        (causal-world-add-derivation-rule! w 'r-override '(node-b . safe) '((node-a . ready)))
        (check (causal-world-derived-at? w 'node-b 'safe 50) => #f)
        ;; Empty-premise ungrounded derivation rule is rejected & counted
        (let ((rej0 (cdr (assq 'poisoned-rules-rejected (causal-world-telemetry w)))))
          (causal-world-add-derivation-rule! w 'r-empty '(node-c . forged) '())
          (check (causal-world-derived-at? w 'node-c 'forged 50) => #f)
          (check (> (cdr (assq 'poisoned-rules-rejected (causal-world-telemetry w))) rej0) => #t))
        ;; Non-finite NaN / +Inf resources fail closed!
        (check (causal-world-set-resource! w 'hsm-active +nan.0 'system-telemetry) => 'invalid-non-finite-resource)
        (check (causal-world-set-resource! w 'hsm-active +inf.0 'system-telemetry) => 'invalid-non-finite-resource)
        (check (causal-world-get-resource w 'hsm-active 'absent) => 'absent)
        ;; Distilled rule with non-finite threshold is rejected fail-closed!
        (check (causal-world-distill-rule! w 'r-nan '((resource< hsm-active +nan.0)) 'halt) => 'rejected-poisoned-rule)
        ;; Partial-interval assertion preserves remaining unknown-fact open assumption
        (check (causal-world-assert-fact! w 'wal 'ok 'unknown 0 100 'nl-lifter-hypothesis 'lifter) => 'admitted)
        (check (causal-world-assert-fact! w 'wal 'ok 'true 0 10 'system-telemetry 'probe) => 'admitted)
        (check (pair? (assoc '(unknown-fact wal ok) (causal-world-open-assumptions-list w))) => #t)
        ;; Lifter patch with inverted interval fails closed without crashing!
        (let ((rep (causal-world-apply-lifter-patch!
                     w '((constraints rpo-zero hsm-quorum-2-of-3 pci-audit-freeze)
                         (facts (wal ok true 50 10))))))
          (check (cdr (assq 'safety-floor-intact rep)) => #t)
          (check (>= (cdr (assq 'authority-conflicts-blocked rep)) 1) => #t))))

    (test-case "RT-53: Think-stream frontier propagation into async probe, post-close rewind rejection & unwind safety"
      (reset-ascent-think-coprocessor-metrics!)
      (install-ascent-think-coprocessor!)
      (unwind-protect
        (let* ((rid "rt53-stream")
               ;; Non-monotone spec (with neg-rules) so frontier-closed?=#f MUST defer!
               (spec (make-ascent-think-spec '() '((a b)) '((c d)) '((x b ok)))))
          (attach-req-ascent-think-stream! rid spec #f 2)
          (ascent-think-set-frontier! rid #f #f)
          ;; Async probe must snapshot frontier-closed?=#f and NOT short-circuit!
          (let ((st1 (ascent-think-observe-piece! rid "<think> fact(x, a, ok)" #f)))
            (check (or (eq? st1 'probe-dispatched)
                       (eq? st1 'await-frontier-closed)
                       (eq? st1 'frontier-open-deferred))
                   => #t))
          (let ((st2 (ascent-think-await-pending! rid #f)))
            (check (not (eq? st2 'short-circuit-think)) => #t))
          ;; Now close frontier and let stream short-circuit cleanly
          (ascent-think-set-frontier! rid #t #f)
          (ascent-think-observe-piece! rid " fact(x, a, ok)" #f)
          (let ((st3 (ascent-think-await-pending! rid #f)))
            (check (or (eq? st3 'short-circuit-think) (eq? st3 'continue)) => #t))
          ;; Explicitly close stream via </think> if still open, then test post-close rewind!
          (ascent-think-observe-piece! rid "</think>" #f)
          (check (ascent-think-request-rewind! rid 100) => 'unresolved)
          (detach-req-ascent-think-stream! rid))
        (shutdown-ascent-think-coprocessor!)))

    (test-case "RT-54: M-Cone hole supervisor rejects duplicate/OOB hole IDs & symmetrically closes ledger+backbone"
      (let* ((sup (start-mcone-hole-supervisor!))
             (bb  (mcone-hole-supervisor-backbone sup))
             (lg  (mcone-hole-supervisor-lease-ledger sup)))
        (unwind-protect
          (let-values (((bw _cb) (%make-mem-bw)))
            (let-values (((em _raw) (make-sse-span-emitter-iface bw 0)))
              (let* ((dag-ok  (decompose-turn-holes MConeHoleEngine. MConeCodingEditRegime.
                                `((hole-template . "head {{HOLE:h0:identifier:4}} mid {{HOLE:h1:identifier:4}} tail")
                                  (dred-epoch . ,(epistemic-backbone-dred-epoch bb)))))
                     (h0      (vector-ref (mcone-hole-dag-holes dag-ok) 0))
                     ;; Forge duplicate hole-id vector #(h0 h0)
                     (bad-dag (make-mcone-hole-dag
                                (mcone-hole-dag-regime-name dag-ok)
                                (mcone-hole-dag-skeleton-prefix dag-ok)
                                (mcone-hole-dag-skeleton-tokens dag-ok)
                                (vector h0 h0)
                                #t
                                (mcone-hole-dag-compile-dred-epoch dag-ok)
                                (mcone-hole-dag-union-read-cone dag-ok)
                                (mcone-hole-dag-union-write-cone dag-ok)))
                     (noop-ba (make-closure-batched-wave-actuator-iface
                                (lambda (_h _s _sl _d _dl _c bn _m)
                                  (vector (make-vector bn (vector 0 -1 0 #t 1000 200 100)) 0))))
                     (treq    (make-mcone-turn-request
                                "rt54-dup" "mock" #t bad-dag MConeCodingEditRegime.
                                em noop-ba (make-msb-bitplane-interval-oracle-iface)
                                (lambda (_t) "x") '(-1)
                                (s64vector 64 100 1000 1) 1024 #f #f #f))
                     (rcpt    (execute-mcone-turn-actor! sup treq)))
                (check (mcone-turn-receipt-status rcpt) => 'aborted)
                (check (mcone-turn-receipt-finish-reason rcpt) => 'invalid_hole_dag))))
          ;; Send 'stop directly via actor protocol: BOTH ledger AND backbone must close!
          (begin
            (mcone-hole-call sup 'stop timeout: 5.0)
            (check (mcone-hole-supervisor-closed? sup) => #t)
            (check (lease-ledger-closed? lg) => #t)
            (check (epistemic-backbone-all-engines-safe? bb) => #f)
            (check (stop-mcone-hole-supervisor! sup) => #f)))))

    (test-case "RT-55: Proof ledger blocks forged disk proof entries, verifies valid save/load & rejects dup/NaN tasks"
      (let* ((cache  (make-proof-oracle-cache))
             (cache2 (make-proof-oracle-cache))
             (path   (string-append "/tmp/kont-rt55-forged-" (number->string (##os-getpid)) ".sexp"))
             (vpath  (string-append "/tmp/kont-rt55-valid-" (number->string (##os-getpid)) ".sexp")))
        (unwind-protect
          (begin
            ;; 1. Legitimate verifier wrap + atomic disk save + reload round-trip
            (let* ((calls 0)
                   (vfn   (wrap-verifier-with-proof-cache
                            cache "sysml" 4
                            (lambda (_b _s _m _r)
                              (set! calls (+ calls 1))
                              '((passed . #t) (oracle-bin . "sysml") (sysml-subprocs . 1) (cbmc-subprocs . 0)))))
                   (r1    (vfn "main" 0 "qwen" '((total-tokens . 12) (total-ple-lookups . 6) (total-nan-inf . 0))))
                   (r2    (vfn "main" 0 "qwen" '((total-tokens . 12) (total-ple-lookups . 6) (total-nan-inf . 0)))))
              (check calls => 1)
              (check (cdr (assq 'passed r1)) => #t)
              (check (cdr (assq 'cache-hit r2)) => #t)
              (check (pair? (proof-cache-save-disk! cache vpath)) => #t)
              (let ((ld (proof-cache-load-disk! cache2 vpath)))
                (check (pair? ld) => #t)
                (check (cdr (assq 'seal-verified ld)) => #t)))
            ;; 2. Craft a VALID-FNV-1a-sealed disk ledger whose entry claims passed=#t with empty cert & nan=1
            (let* ((seal-obj (lambda (o) (fnv32-string (with-output-to-string (lambda () (write o))))))
                   (body     (list (list "sysml" 4 0 12 4 1) #t "sysml" ""))
                   (row      (list body (seal-obj body)))
                   (payload  (list 'kont-idwr-proof-ledger-v1 (list row)))
                   (eseal    (seal-obj payload)))
              (call-with-output-file (list path: path truncate: #t)
                (lambda (p) (write (list payload eseal) p)))
              (check (proof-cache-load-disk! cache path) => #f))
            ;; 3. Duplicate task IDs and NaN weight in schedule-epistemic-subgraph fail closed!
            (check (schedule-epistemic-subgraph
                     '(((id . "t1") (model . "qwen") (weight . 2) (deps . ()))
                       ((id . "t1") (model . "qwen") (weight . 3) (deps . ()))))
                   => #f)
            (check (schedule-epistemic-subgraph
                     `(((id . "t1") (model . "qwen") (weight . ,+nan.0) (deps . ()))))
                   => #f))
          (for-each (lambda (p)
                      (when (file-exists? p)
                        (with-catch void (lambda () (delete-file p)))))
                    (list path vpath)))))

    (test-case "RT-56: Unified EMMU serving plane enforces causal firewall quarantine & strict booleans"
      (reset-emmu-session-telemetry!)
      ;; 1. Trip firewall on tenant 77
      (let-values (((c1 _ct1 b1)
                    (dispatch-emmu-unified-wave-route
                      "POST" "/v1/emmu/sessions/firewall"
                      (tl-to-json (hash ("tenant_domain" 77) ("action" "trip"))))))
        (check c1 => 200)
        (check (hash-get (tl-parse-json b1) "quarantined") => #t))
      ;; 2. Truthy string "false" MUST NOT reset quarantined firewall -> HTTP 422!
      (let-values (((c2 _ct2 _b2)
                    (dispatch-emmu-unified-wave-route
                      "POST" "/v1/emmu/sessions/firewall"
                      (tl-to-json (hash ("tenant_domain" 77)
                                        ("action" "reset")
                                        ("verified_recovery" "false")
                                        ("dred_clean" #t))))))
        (check c2 => 422))
      ;; 3. Quarantined tenant 77 MUST be blocked (HTTP 403) across unified-wave, sessions/wave, governed-wave!
      (let ((wave-body (tl-to-json (hash ("tenant_domain" 77) ("req_cand_lists" '((1 2 3)))))))
        (let-values (((cu _ctu _bu) (dispatch-emmu-unified-wave-route "POST" "/v1/emmu/unified-wave" wave-body))
                     ((cs _cts _bs) (dispatch-emmu-unified-wave-route "POST" "/v1/emmu/sessions/wave" wave-body))
                     ((cg _ctg _bg) (dispatch-emmu-unified-wave-route "POST" "/v1/emmu/sessions/governed-wave" wave-body)))
          (check cu => 403)
          (check cs => 403)
          (check cg => 403)))
      (reset-emmu-session-telemetry!))

    (test-case "RT-57: Turn-span isolates zero-key suffix drafters, blocks post-[DONE] SSE & rejects negative temp"
      ;; 1. sys-h=0, file-h=0 MUST NOT share a cached suffix drafter across sessions;
      ;;    non-zero (sys-h, file-h) chunk drafters share, while BPE prompt-token drafters isolate per turn!
      (let ((sd1 (workspace-suffix-drafter-for-turn! 0 0 '("a") '()))
            (sd2 (workspace-suffix-drafter-for-turn! 0 0 '("b") '()))
            (sd3 (workspace-suffix-drafter-for-turn! 42 99 '("chunk-301") '()))
            (sd4 (workspace-suffix-drafter-for-turn! 42 99 '("chunk-301") '()))
            (sd5 (workspace-suffix-drafter-for-turn! 42 99 '() '(301 302 303)))
            (sd6 (workspace-suffix-drafter-for-turn! 42 99 '() '(301 302 303))))
        (check (not (eq? sd1 sd2)) => #t)
        (check (eq? sd3 sd4) => #t)
        (check (not (eq? sd5 sd6)) => #t))
      ;; 2. LiveSseSpanEmitter blocks ALL delta/final writes after [DONE]!
      (let-values (((bw cb) (%make-mem-bw)))
        (let-values (((em-iface raw) (make-sse-span-emitter-iface bw 0)))
          (using (em em-iface :- SpanEmitterIface)
            (check (> (em.emit-delta! "req-1" "mock" #t "hello") 0) => #t)
            (check (> (em.emit-done!) 0) => #t)
            (check (sse-emitter-done-count raw) => 1)
            (let ((bytes-at-done (%mem-bw-total-bytes cb)))
              ;; Second DONE, late delta, and late final MUST all return 0 and write 0 bytes!
              (check (em.emit-done!) => 0)
              (check (em.emit-delta! "req-1" "mock" #t "late-corrupt") => 0)
              (check (em.emit-final! "req-1" "mock" #t "stop" #f #f) => 0)
              (check (%mem-bw-total-bytes cb) => bytes-at-done)))))
      ;; 3. Negative / -Inf temperature sanitized to cold (1.0) in decompose-openai-messages-cones!
      (let-values (((sum-neg _cm _sh _fh _hh _ih _cc)
                    (decompose-openai-messages-cones #f "hello" #f -1.0 1))
                   ((sum-inf _cm2 _sh2 _fh2 _hh2 _ih2 _cc2)
                    (decompose-openai-messages-cones #f "hello" #f -inf.0 1)))
        (check (fl> (request-signal-summary-temperature sum-neg) 0.0) => #t)
        (check (fl> (request-signal-summary-temperature sum-inf) 0.0) => #t)))))
