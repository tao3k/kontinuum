;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Red-Blue PBT & Quantitative Hardware/Engine Benchmarks for:
;;;   - RFC-0004 §3.5: `M-Cone x Super32 x Ascend DaVinci Ping-Pong UB-Cube` (`bts6a`)
;;;   - RFC-0004 §3.2.3/§3.3.3: `4B -> 26B` `<= 2 KB` Certified Lemma Capsule (`bts6b`)
;;;   - RFC-0004 §3.6A: Per-Step Streaming Epistemic Decode Transducer & `SpanOracleIface` (`bts7a`)
;;;   - RFC-0004 §3.6B: Crash-Atomic A/B Superblock Capsule `PackStore` & `L0` Warm-Boot (`bts7b`)
;;;   - RFC-0004 §3.6C: Epistemic Speculative Draft-Verify (`4B -> 26B`) Batch Scheduler (`bts7c`)

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/std/algorithms/interval-pruner
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/std/algorithms/epistemic-tlb-slab
        :tao3k/kontinuum/runtime/wavefront/continuation-batch
        :tao3k/kontinuum/kernel/tile-schedule/ascend-davinci-ub-cube-router
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/reasoning/temporal-causality/think-risk-semiring
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-cone-spec/oracle
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-ast
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-fold
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-ascent-coupling
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-wy-fold
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-mcone-actor
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-ascend-super32
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-lemma-capsule
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-capsule-packstore
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-decode-hook
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-speculative-scheduler
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-frame-batch-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/objects)

(export thought-graph-ascend-capsule-pbt-test)

(def (%make-char-bpe-codec)
  (make-closure-bpe-codec-iface
    (lambda ((s : :string))
      (let ((n (string-length s)))
        (let lp ((i 0) (acc '()))
          (if (fx>= i n) (reverse acc)
              (lp (fx+ i 1) (cons (fx+ 100 (char->integer (string-ref s i))) acc))))))
    (lambda ((toks : :list))
      (list->string
        (map (lambda (t) (integer->char (fxmax 0 (fx- (:- t :fixnum) 100)))) toks)))))

;; Helper constructing a MAC-signed negative-margin capsule to prove Gate 9b fail-closed rejection.
(def (%make-neg-margin-signed-capsule (base : thought-certified-lemma-capsule))
  => thought-certified-lemma-capsule
  (using (c base :- thought-certified-lemma-capsule)
    (let* ((mu2-milli (inexact->exact (flround (fl* c.post-softcap-mu2 1000.0))))
           (sexp      (list c.magic c.capsule-version c.source-model-id c.source-silicon-tier
                            c.goal-id c.spec-digest-u60 c.lineage-epoch c.solved-lemmas
                            c.total-risk-milli c.completeness-witness? c.ood-clear?
                            -5 mu2-milli c.reclaimed-dirty-tokens))
           (u8v       (string->utf8 (call-with-output-string (lambda (p) (write sexp p)))))
           (mac       (compute-lemma-capsule-mac-u60 u8v)))
      (make-thought-certified-lemma-capsule
        c.magic c.capsule-version c.source-model-id c.source-silicon-tier
        c.goal-id c.spec-digest-u60 c.lineage-epoch c.solved-lemmas
        c.ascent-support-facts c.total-risk-milli c.completeness-witness?
        c.ood-clear? -5 c.post-softcap-mu2 c.reclaimed-dirty-tokens
        u8v c.ib-upper-bits mac))))

(def (%corrupt-file-byte! (path : :string) (offset : :fixnum))
  (let* ((sz  (file-info-size (file-info path #f)))
         (buf (make-u8vector sz 0)))
    (let ((in (open-input-file path)))
      (dynamic-wind void (lambda () (read-subu8vector buf 0 sz in)) (lambda () (close-input-port in))))
    (let ((idx (fxmin (fxmax 0 offset) (fx- sz 1))))
      (u8vector-set! buf idx (bitwise-xor (u8vector-ref buf idx) #xFF)))
    (let ((out (open-output-file (list path: path create: 'maybe truncate: #t))))
      (dynamic-wind
        void
        (lambda () (write-subu8vector buf 0 sz out) (force-output out))
        (lambda () (close-output-port out))))))

(def (%rm-dir-files! (dir : :string))
  (when (file-exists? dir)
    (for-each (lambda (f)
                (let ((p (string-append dir "/" f)))
                  (with-catch void (lambda () (delete-file p)))))
              (directory-files dir))
    (with-catch void (lambda () (delete-directory dir)))))

(def thought-graph-ascend-capsule-pbt-test
  (test-suite "RFC-0004 §3.5/§3.6 Ascend Super32, <=2KB Capsule, A/B PackStore, Transducer & Speculative Batch PBT"

    ;; ------------------------------------------------------------------------
    ;; 1. Super32 Outward-Interval Pruner vs Mean-Pooled VSA-64 Antithetic Guards
    ;; ------------------------------------------------------------------------
    (test-case "Super32 outward-rounded FP16 interval pruner guarantees 0 false negatives on antithetic guards"
      (let ((audit (audit-super32-vs-mean-pool-antithetic
                     64 128
                     antithetic-guard-blocks: '(8 19 37 52)
                     condensed-salient-blocks: '(4 12 27 44)
                     n-sink-blocks: 2
                     n-local-blocks: 2
                     threshold: 1.2)))
        (check (super32-antithetic-audit-report-super32-false-negatives audit) => 0)
        (check (super32-antithetic-audit-report-meanpool-false-negatives audit) => 4)
        (check (fx>= (super32-antithetic-audit-report-super32-pruned-ratio-pct audit) 75) => #t)
        (let ((kept (super32-antithetic-audit-report-super32-kept-indices audit)))
          (for-each (lambda (b) (check (and (memv b kept) #t) => #t))
                    '(0 1 8 19 37 52 62 63))))
      (let ((q (make-f32vector 128 0.08)))
        (let-values (((slab _raw) (build-super32-reasoning-prefix-slab 32 128 q weaver-domain-tag: 7)))
          (check (prune-super32-mcone-wave-union slab (list q) 32 req-weaver-domain: 99) => '())
          (interval-pruner-close! slab))))

    ;; ------------------------------------------------------------------------
    ;; 2. M-Cone Wave x WY-Fold L1-Spine x Ascend Ping-Pong UB-Cube J/VCA Crossover
    ;; ------------------------------------------------------------------------
    (test-case "M-Cone wave width x WY-Fold L1-spine unlocks Ascend Ping-Pong UB-Cube J/VCA Pareto optimum"
      (let* ((d  128)
             (q0 (make-f32vector d 0.088))
             (q1 (make-f32vector d 0.087))
             (q2 (make-f32vector d 0.089))
             (q3 (make-f32vector d 0.086)))
        (let-values (((slab _raw)
                      (build-super32-reasoning-prefix-slab
                        128 d q0
                        antithetic-guard-blocks: '(8 19 37 52 71 94 108 119)
                        condensed-salient-blocks: '(4 12 22 31 44 58 67 79))))
          (let* ((s1 (schedule-mcone-wave-super32-ascend
                       slab (list q0) 128 stage-idx: 0 n-q-heads: 64 n-kv-heads: 4 head-dim: d))
                 (p1 (mcone-super32-wave-schedule-dispatch-plan s1)))
            (check (mcone-super32-wave-schedule-kv-residency s1) => 'l1-spine)
            (check (mcone-super32-wave-schedule-margin-certificate s1) => 'skip-safe)
            (check (ascend-ub-cube-dispatch-plan-island p1) => 'asymmetric-vector-ub)
            (check (ascend-ub-cube-dispatch-plan-active-power-mw p1) => 9500))

          (let* ((s2-short (schedule-mcone-wave-super32-ascend
                             slab (list q0 q1) 128 stage-idx: 1 n-q-heads: 64 n-kv-heads: 4 head-dim: d))
                 (p2-short (mcone-super32-wave-schedule-dispatch-plan s2-short))
                 (s2-g32   (schedule-mcone-wave-super32-ascend
                             slab (list q0 q1) 128 stage-idx: 1 n-q-heads: 64 n-kv-heads: 2 head-dim: d))
                 (p2-g32   (mcone-super32-wave-schedule-dispatch-plan s2-g32))
                 (s3       (schedule-mcone-wave-super32-ascend
                             slab (list q0 q1 q2) 128 stage-idx: 1 n-q-heads: 64 n-kv-heads: 4 head-dim: d))
                 (p3       (mcone-super32-wave-schedule-dispatch-plan s3))
                 (s4       (schedule-mcone-wave-super32-ascend
                             slab (list q0 q1 q2 q3) 128 stage-idx: 2 n-q-heads: 64 n-kv-heads: 4 head-dim: d))
                 (p4       (mcone-super32-wave-schedule-dispatch-plan s4)))
            (check (ascend-ub-cube-dispatch-plan-island p2-short) => 'asymmetric-vector-ub)
            (check (ascend-ub-cube-dispatch-plan-island p2-g32) => 'ping-pong-ub-packed-cube)
            (check (ascend-ub-cube-dispatch-plan-island p3) => 'ping-pong-ub-packed-cube)
            (check (ascend-ub-cube-dispatch-plan-effective-q-rows p3) => 48)
            (check (ascend-ub-cube-dispatch-plan-cube-read-bank p3) => 1)
            (check (ascend-ub-cube-dispatch-plan-vector-write-bank p3) => 0)
            (check (ascend-ub-cube-dispatch-plan-ub-used-kib p3) => 152)
            (check (fl< (ascend-ub-cube-dispatch-plan-predicted-uj p3)
                        (ascend-ub-cube-dispatch-plan-vector-uj p3)) => #t)
            (check (ascend-ub-cube-dispatch-plan-island p4) => 'ping-pong-ub-packed-cube)
            (check (fl= (ascend-ub-cube-dispatch-plan-cube-row-util-pct p4) 100.0) => #t))

          (let* ((s3-hbm (schedule-mcone-wave-super32-ascend
                           slab (list q0 q1 q2) 128
                           wy-folded-l1-eligible?: #f n-q-heads: 64 n-kv-heads: 4 head-dim: d))
                 (s-therm (schedule-mcone-wave-super32-ascend
                            slab (list q0 q1 q2 q3) 128 thermal-cap-mw: 20000))
                 (s-ubovf (schedule-mcone-wave-super32-ascend
                            slab (list q0 q1 q2 q3) 128 stream-super32-chunk: 12)))
            (check (ascend-ub-cube-dispatch-plan-island
                     (mcone-super32-wave-schedule-dispatch-plan s3-hbm))
                   => 'asymmetric-vector-ub)
            (check (ascend-ub-cube-dispatch-plan-island
                     (mcone-super32-wave-schedule-dispatch-plan s-therm))
                   => 'asymmetric-vector-ub)
            (check (ascend-ub-cube-dispatch-plan-island
                     (mcone-super32-wave-schedule-dispatch-plan s-ubovf))
                   => 'thermal-or-ub-rejected))
          (interval-pruner-close! slab)))

      (let ((rows (benchmark-mcone-super32-ascend-topologies)))
        (check (length rows) => 4)
        (for-each (lambda (r)
                    (check (mcone-ascend-jvca-bench-row-super32-false-negatives r) => 0)
                    (check (fx<= (mcone-ascend-jvca-bench-row-peak-ub-used-kib r) 256) => #t)
                    (check (fx>= (mcone-ascend-jvca-bench-row-energy-reduction-x100 r) 1000) => #t))
                  rows)))

    ;; ------------------------------------------------------------------------
    ;; 3. Cross-Model (`4B -> 26B`) <= 2 KB Certified Lemma Capsule & 9-Gate Firewall
    ;; ------------------------------------------------------------------------
    (test-case "Cross-model 4B->26B <=2KB Certified Lemma Capsule zero-re-reasoning mount & 9-gate mutant kills"
      (let* ((spec     (make-ascent-think-spec
                         '() '((within certified_bound)) '((nonzero zero))
                         '((denom nonzero true) (bound certified_bound 152KiB))))
             (bad-spec (make-ascent-think-spec
                         '() '((within different_goal)) '((nonzero zero))
                         '((denom nonzero true))))
             (holes0   (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'pending "")
                             (make-thought-ast-hole 'g2 '(g1)   2 #f 0 0 'pending "")
                             (make-thought-ast-hole 'g4 '(g1)   4 #f 0 0 'pending "")))
             (profs-ok (list (make-thought-hole-risk-profile 'g1 0.994 0.003 65)
                             (make-thought-hole-risk-profile 'g2 0.992 0.003 70)
                             (make-thought-hole-risk-profile 'g4 0.991 0.004 75)))
             (emmu-26b (make-short-circuit-emmu-instance "pbt-26b-emmu" 32)))
        (let-values (((doc-pending spanned)
                      (render-thought-graph-ast-document holes0 'g5 '(g2 g4)))
                     ((doc-solved solved-spanned)
                      (render-thought-graph-ast-document
                        (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'solved "denom:nonzero:true")
                              (make-thought-ast-hole 'g2 '(g1)   2 #f 0 0 'solved "step:verified:ok")
                              (make-thought-ast-hole 'g4 '(g1)   4 #f 0 0 'solved "bound:within:152KiB"))
                        'g5 '(g2 g4))))
          (let-values (((ok? _rsn cap-raw)
                        (export-certified-thought-lemma-capsule
                          doc-solved spec meta-holes: solved-spanned risk-profiles: profs-ok
                          min-logit-margin-milli: 52 post-softcap-mu2: 4.92 reclaimed-dirty-tokens: 504)))
            (check ok? => #t)
            (let* ((cap (:- cap-raw thought-certified-lemma-capsule))
                   (mnt (mount-certified-lemma-capsule-into-target!
                          cap doc-pending spec (make-thought-ternary-cut-root 16 4 0 1 0)
                          target-meta-holes: spanned emmu-opt: emmu-26b emmu-slot: 3)))
              (check (thought-capsule-mount-outcome-mounted? mnt) => #t)
              (check (thought-capsule-mount-outcome-target-re-reasoning-waves mnt) => 0)
              (check (thought-capsule-mount-outcome-l0-graduated? mnt) => #t)
              (check (thought-capsule-verify-verdict-reason
                       (verify-thought-lemma-capsule-firewall cap spec max-bytes: 100))
                     => 'exceeds-2kb-capsule-wire-ceiling)
              (check (thought-capsule-verify-verdict-reason
                       (verify-thought-lemma-capsule-firewall cap spec max-ib-bits: 64))
                     => 'exceeds-information-bottleneck-ceiling)
              (check (thought-capsule-verify-verdict-reason
                       (verify-thought-lemma-capsule-firewall cap spec hmac-key-u60: #x12345))
                     => 'forged-capsule-mac-or-wire-tamper)
              (check (thought-capsule-verify-verdict-reason
                       (verify-thought-lemma-capsule-firewall cap bad-spec))
                     => 'cross-model-spec-digest-mismatch)
              (check (thought-capsule-verify-verdict-reason
                       (verify-thought-lemma-capsule-firewall cap spec target-lineage-epoch: 2))
                     => 'stale-capsule-lineage-epoch)
              (check (thought-capsule-verify-verdict-reason
                       (verify-thought-lemma-capsule-firewall cap spec tau-cert-milli: 5))
                     => 'target-ascent-reverification-failed)
              (check (thought-capsule-verify-verdict-reason
                       (verify-thought-lemma-capsule-firewall (%make-neg-margin-signed-capsule cap) spec))
                     => 'negative-tier-c-margin-witness))))))

    ;; ------------------------------------------------------------------------
    ;; 4. Crash-Atomic A/B Superblock Capsule PackStore & EMMU L0 Warm-Boot (`bts7b`)
    ;; ------------------------------------------------------------------------
    (test-case "Crash-atomic A/B superblock capsule PackStore bit-rot fallback & EMMU L0 warm-boot"
      (let* ((ps-dir ".gerbil/test-capsule-ab-ps")
             (_      (%rm-dir-files! ps-dir))
             (spec1  (make-ascent-think-spec
                       '() '((within certified_bound)) '((nonzero zero))
                       '((denom nonzero true) (bound certified_bound 152KiB))))
             (spec2  (make-ascent-think-spec
                       '() '((ready verified_ready)) '((nonzero zero))
                       '((gate verified_ready ok))))
             (doc1   "thought {\n  hole g1 = [root] : solved(\"denom:nonzero:true\");\n  hole g4 = [g1] : solved(\"bound:within:152KiB\");\n  goal g5 = [g1, g4];\n}")
             (doc2   "thought {\n  hole g1 = [root] : solved(\"gate:ready:ok\");\n  goal g2 = [g1];\n}")
             (cache-w (create-thought-capsule-cache 8 1)))
        (dynamic-wind
          void
          (lambda ()
            (let-values (((_ok1 _r1 cap1) (export-certified-thought-lemma-capsule doc1 spec1 min-logit-margin-milli: 52))
                         ((_ok2 _r2 cap2) (export-certified-thought-lemma-capsule doc2 spec2 min-logit-margin-milli: 48)))
              ;; Gen 1 commit (superblock B) with `cap1`
              (check (thought-capsule-cache-put! cache-w (:- cap1 thought-certified-lemma-capsule) spec1)
                     => 'zero-re-reasoning-admitted)
              (let ((c1 (commit-thought-capsule-packstore! ps-dir cache-w)))
                (check (capsule-packstore-commit-receipt-ok? c1) => #t)
                (check (capsule-packstore-commit-receipt-generation c1) => 1))

              ;; Simulated SIGKILL mid-commit (`'after-pack`) does NOT corrupt Gen 1!
              (let ((c-crash (commit-thought-capsule-packstore!
                               ps-dir cache-w simulate-crash-stage: 'after-pack)))
                (check (capsule-packstore-commit-receipt-ok? c-crash) => #f))

              ;; Gen 3 commit (superblock B or A) adding `cap2` -> 2 entries persisted!
              (check (thought-capsule-cache-put! cache-w (:- cap2 thought-certified-lemma-capsule) spec2)
                     => 'zero-re-reasoning-admitted)
              (let* ((c2  (commit-thought-capsule-packstore! ps-dir cache-w))
                     (g2  (capsule-packstore-commit-receipt-generation c2))
                     (c-r (create-thought-capsule-cache 8 1))
                     (em0 (make-short-circuit-emmu-instance "warm-l0-ok" 16))
                     (h-ok (hydrate-thought-capsule-packstore!
                             ps-dir c-r (list spec1 spec2) emmu-opt: em0)))
                (check (capsule-packstore-commit-receipt-ok? c2) => #t)
                (check (capsule-packstore-hydrate-receipt-ok? h-ok) => #t)
                (check (capsule-packstore-hydrate-receipt-hydrated-count h-ok) => 2)
                (check (capsule-packstore-hydrate-receipt-l0-warmed-count h-ok) => 2)

                ;; Corrupt newest generation `g2`'s `capsule_wires_<g2>.bin` sidecar ->
                ;; MUST detect CRC32C bit-rot and automatically fall back to intact Gen 1!
                ;; (Wait: ensure Gen 1 and `g2` live in opposite parity slots A vs B: if `g2 = 3` (odd),
                ;;  commit one more even Gen 4 first, then corrupt Gen 4's sidecar so odd Gen 3 recovers!)
                (let* ((c-even (if (fx= (fxand g2 1) 1)
                                 (commit-thought-capsule-packstore! ps-dir cache-w)
                                 c2))
                       (g-top  (capsule-packstore-commit-receipt-generation c-even))
                       (_      (%corrupt-file-byte! (capsule-packstore-wires-path ps-dir g-top) 14))
                       (c-fb   (create-thought-capsule-cache 8 1))
                       (em-fb  (make-short-circuit-emmu-instance "warm-l0-fb" 16))
                       (h-fb   (hydrate-thought-capsule-packstore!
                                 ps-dir c-fb (list spec1 spec2) emmu-opt: em-fb)))
                  (check (capsule-packstore-hydrate-receipt-ok? h-fb) => #t)
                  (check (capsule-packstore-hydrate-receipt-fallback-used? h-fb) => #t)
                  (check (capsule-packstore-hydrate-receipt-status h-fb) => 'hydrated-ab-fallback)
                  (check (fx>= (capsule-packstore-hydrate-receipt-hydrated-count h-fb) 1) => #t))

                ;; Policy-epoch provenance drift (`epoch = 99`) fails closed (`0` stale capsules loaded)!
                (let* ((c-drift (create-thought-capsule-cache 8 99))
                       (h-drift (hydrate-thought-capsule-packstore! ps-dir c-drift (list spec1 spec2))))
                  (check (capsule-packstore-hydrate-receipt-ok? h-drift) => #f)
                  (check (capsule-packstore-hydrate-receipt-status h-drift) => 'provenance-drift)
                  (check (thought-capsule-cache-count c-drift) => 0)))))
          (lambda () (%rm-dir-files! ps-dir)))))

    ;; ------------------------------------------------------------------------
    ;; 5. Per-Step Epistemic Decode Transducer & Thin `SpanOracleIface` Leaf (`bts7a`)
    ;; ------------------------------------------------------------------------
    (test-case "Per-step streaming Epistemic Decode Transducer, R1-Hard leaf oracle & warm capsule intercept"
      (let* ((codec (%make-char-bpe-codec))
             (oif   (compile-request-structural-oracle
                      '(("thinking_grammar" . "thought-graph-ast"))
                      (lambda (s) (BpeCodecIface-encode-text codec s))
                      #f
                      (lambda (toks) (BpeCodecIface-decode-tokens codec toks)))))
        (check (SpanOracleIface? oif) => #t)
        (let* ((buf  (make-s32vector 32 0))
               (n    (SpanOracleIface-probe-forced-span! oif -1 buf 32))
               (toks (let lp ((i 0) (acc '()))
                       (if (fx>= i n) (reverse acc)
                           (lp (fx+ i 1) (cons (s32vector-ref buf i) acc))))))
          (check (BpeCodecIface-decode-tokens codec toks) => "thought{hole")))

      ;; Streaming Cold-Turn -> Culprit Rewind -> Short-Circuit Close -> Warm-Turn 0-Wave Intercept!
      (let* ((codec (%make-char-bpe-codec))
             (spec  (make-ascent-think-spec
                      '() '((within certified_bound)) '((nonzero zero))
                      '((denom nonzero true) (bound certified_bound 152KiB))))
             (cache (create-thought-capsule-cache 8 1))
             (emmu  (make-short-circuit-emmu-instance "transducer-emmu" 32))
             (qref  (make-f32vector 128 0.088)))
        (let-values (((doc0 spanned)
                      (render-thought-graph-ast-document
                        (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'pending "")
                              (make-thought-ast-hole 'g4 '(g1)   2 #f 0 0 'pending ""))
                        'g5 '(g1 g4)))
                     ((slab _raw)
                      (build-super32-reasoning-prefix-slab 64 128 qref)))
          (let* ((tr1 (create-epistemic-decode-transducer
                        spec 'g5 doc0
                        meta-holes: spanned
                        bpe-codec-opt: codec
                        min-think-budget: 32
                        min-stable-k: 3
                        super32-slab-opt: slab
                        n-prefix-blocks: 64
                        capsule-cache-opt: cache
                        emmu-opt: emmu
                        emmu-slot: 4))
                 (d0  (epistemic-decode-transducer-begin-turn! tr1)))
            ;; Cold start emits R1-Hard forced prefix `"thought{hole"` + Vector/UB B_Q=1 schedule!
            (check (epistemic-decode-step-directive-action d0) => 'emit-r1-forced-prefix)
            (check (fx> (s32vector-length (epistemic-decode-step-directive-forced-r1-tokens d0)) 0) => #t)
            ;; Partial mid-clause chunk skips CST/Datalog in O(1)
            (let ((d1 (epistemic-decode-transducer-step!
                        tr1 "thought {\n  hole g1 = [root] : solved(\"denom:nonzero:true\""
                        answer-vote: 'ans-ok)))
              (check (epistemic-decode-step-directive-action d1) => 'continue-decode)
              (check (epistemic-decode-step-directive-reason d1) => 'mid-clause-streaming))
            ;; Finish valid frame + fold 120 dirty tokens into 2 lemma vecs -> closes `<think>` & caches capsule!
            (let* ((lv (list (make-f32vector 16 0.05) (make-f32vector 16 0.04)))
                   (rp (make-thought-hole-risk-profile 'g1 0.994 0.003 65))
                   (d2 (epistemic-decode-transducer-step!
                         tr1 ");\n  hole g4 = [g1] : solved(\"bound:within:152KiB\");\n  goal g5 = [g1, g4];\n}"
                         answer-vote: 'ans-ok
                         dirty-step-tokens: 120
                         lemma-token-vecs: lv
                         hole-risk-profile-opt: rp)))
              (check (epistemic-decode-step-directive-action d2) => 'force-close-think-r1-hard)
              (check (epistemic-decode-step-directive-inject-text d2) => "</think>\n\n")
              (check (epistemic-decode-step-directive-l0-graduated? d2) => #t)
              (check (epistemic-decode-step-directive-reclaimed-kv-tokens d2) => 118)
              (check (thought-capsule-cache-count cache) => 1))

            ;; Second turn on same `(spec, g5)` intercepts at Step 0 with 0 `<think>` re-reasoning waves!
            (let* ((tr2   (create-epistemic-decode-transducer
                            spec 'g5 doc0
                            meta-holes: spanned
                            capsule-cache-opt: cache
                            emmu-opt: emmu
                            emmu-slot: 5))
                   (d-warm (epistemic-decode-transducer-begin-turn! tr2)))
              (check (epistemic-decode-step-directive-action d-warm) => 'warm-capsule-bypass-think)
              (check (epistemic-decode-step-directive-re-reasoning-waves d-warm) => 0)
              (check (epistemic-decode-step-directive-inject-text d-warm) => "</think>\n\n")
              (check (epistemic-decode-step-directive-l0-graduated? d-warm) => #t)))
          (interval-pruner-close! slab))))

    ;; ------------------------------------------------------------------------
    ;; 6. Epistemic Speculative Draft-Verify (`4B -> 26B`) Batch Scheduler (`bts7c`)
    ;; ------------------------------------------------------------------------
    (test-case "Epistemic speculative 4B->26B batch scheduler coalesces tie-band onto Ping-Pong UB-Cube"
      (let* ((spec   (make-ascent-think-spec
                       '() '((within certified_bound)) '((nonzero zero))
                       '((denom nonzero true) (bound certified_bound 152KiB))))
             (holes0 (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'pending "")
                           (make-thought-ast-hole 'g4 '(g1)   2 #f 0 0 'pending "")))
             (emmu   (make-short-circuit-emmu-instance "batch-spec-emmu" 64))
             (cache  (create-thought-capsule-cache 16 1)))
        (let-values (((doc-pending spanned)
                      (render-thought-graph-ast-document holes0 'g5 '(g1 g4)))
                     ((doc-solved solved-spanned)
                      (render-thought-graph-ast-document
                        (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'solved "denom:nonzero:true")
                              (make-thought-ast-hole 'g4 '(g1)   2 #f 0 0 'solved "bound:within:152KiB"))
                        'g5 '(g1 g4))))
          (let-values (((_ok1 _r1 cap-clear-raw)
                        (export-certified-thought-lemma-capsule
                          doc-solved spec meta-holes: solved-spanned min-logit-margin-milli: 52))
                       ((_ok2 _r2 cap-tie-raw)
                        (export-certified-thought-lemma-capsule
                          doc-solved spec meta-holes: solved-spanned min-logit-margin-milli: 18)))
            (let* ((cap-clear (:- cap-clear-raw thought-certified-lemma-capsule))
                   (cap-tie   (:- cap-tie-raw   thought-certified-lemma-capsule))
                   (cap-bad   (%make-neg-margin-signed-capsule cap-clear))
                   (mk-cand   (lambda ((sid : :fixnum) (cp : thought-certified-lemma-capsule))
                                (make-epistemic-draft-slot-candidate
                                  sid doc-pending spanned spec
                                  (make-thought-ternary-cut-root 16 4 0 1 0) 1 cp)))
                   ;; 8-slot batch: 4 clear (`0..3`), 3 tie-band (`4..6` -> coalesced `B_tie = 3`, `M_eff = 48` Cube!), 1 tainted (`7`)
                   (batch     (list (mk-cand 0 cap-clear) (mk-cand 1 cap-clear)
                                    (mk-cand 2 cap-clear) (mk-cand 3 cap-clear)
                                    (mk-cand 4 cap-tie)   (mk-cand 5 cap-tie)
                                    (mk-cand 6 cap-tie)   (mk-cand 7 cap-bad)))
                   (plan      (schedule-epistemic-speculative-verify-batch!
                                batch capsule-cache-opt: cache emmu-opt: emmu)))
              (check (epistemic-speculative-batch-plan-zero-rereason-slot-ids plan) => '(0 1 2 3))
              (check (epistemic-speculative-batch-plan-tie-reanchor-slot-ids plan) => '(4 5 6))
              (check (epistemic-speculative-batch-plan-rejected-slot-ids plan) => '(7))
              ;; 3 tie-band requests coalesced into 1 single `26B` UB-Cube verification wave (`M_eff = 48`)!
              (check (epistemic-speculative-batch-plan-target-26b-verify-waves plan) => 1)
              (let ((tp (:- (epistemic-speculative-batch-plan-tie-wave-dispatch-opt plan)
                            ascend-ub-cube-dispatch-plan))
                    (cp (:- (epistemic-speculative-batch-plan-cert-fold-dispatch-opt plan)
                            ascend-ub-cube-dispatch-plan)))
                (check (ascend-ub-cube-dispatch-plan-island tp) => 'ping-pong-ub-packed-cube)
                (check (ascend-ub-cube-dispatch-plan-effective-q-rows tp) => 48)
                (check (ascend-ub-cube-dispatch-plan-island cp) => 'ping-pong-ub-packed-cube)
                (check (ascend-ub-cube-dispatch-plan-effective-q-rows cp) => 64))))))

      ;; Live 3-Regime Batch Throughput Benchmark (`4, 8, 12, 16` concurrent requests)
      (let ((rows (benchmark-epistemic-speculative-batch-regimes)))
        (check (length rows) => 4)
        (for-each
          (lambda (r)
            (check (fx>= (epistemic-speculative-bench-row-target-26b-kv-reduction-x100 r) 6000) => #t)
            (check (fx>= (epistemic-speculative-bench-row-throughput-gain-vs-26b-x100 r) 800) => #t)
            (check (fx>= (epistemic-speculative-bench-row-throughput-gain-vs-tokspec-x100 r) 350) => #t))
          rows))

    ;; ------------------------------------------------------------------------
    ;; 7. Two-Tier `WY-Delta` (`d <= 16`) -> `CoW Scratch Slab` (`d > 16`) (`bts8a`)
    ;; ------------------------------------------------------------------------
    (test-case "Two-Tier WY-Delta (d<=16, <=24 MiB SLC) promotes to CoW scratch slab (d>16) & reclaims in O(1)"
      (let* ((cut0 (make-thought-ternary-cut-root 16 4 0 1 0))
             (gov  (create-thought-two-tier-slab-governor cut0))
             (lv   (list (make-f32vector 16 0.05) (make-f32vector 16 0.04))))
        (check (thought-two-tier-slab-governor-disjoint-wy-buffers? gov) => #t)
        ;; Depth 12 <= 16 stays in Tier-1 Shared Read-Only SLC (`<= 24 MiB`)
        (check (two-tier-slab-step-explore! gov 12) => 'tier1-wy-delta-slc)
        (check (thought-two-tier-slab-governor-wy-rank-used gov) => 12)
        (check (fx<= (thought-two-tier-slab-governor-slc-resident-kib gov) +wy-tier1-slc-cap-kib+) => #t)
        (check (thought-two-tier-slab-governor-cow-promotions gov) => 0)
        ;; Depth 12 + 9 = 21 > 16 atomically promotes to Tier-2 CoW scratch slab!
        (check (two-tier-slab-step-explore! gov 9) => 'tier2-cow-scratch-slab)
        (check (thought-two-tier-slab-governor-wy-rank-used gov) => 16)
        (check (fx<= (thought-two-tier-slab-governor-slc-resident-kib gov) +wy-tier1-slc-cap-kib+) => #t)
        (check (fx> (thought-two-tier-slab-governor-cow-scratch-kib gov) 0) => #t)
        (check (thought-two-tier-slab-governor-cow-promotions gov) => 1)
        ;; Subgoal WY-Fold reclaims CoW scratch slab in O(1) and resets Tier-1 WY rank to 0!
        (let ((folded (two-tier-slab-fold-or-rewind! gov 'wy-fold-commit lemma-token-vecs: lv)))
          (check (thought-two-tier-slab-governor-active-tier gov) => 'tier1-wy-delta-slc)
          (check (thought-two-tier-slab-governor-exploration-depth gov) => 0)
          (check (thought-two-tier-slab-governor-wy-rank-used gov) => 0)
          (check (thought-two-tier-slab-governor-cow-scratch-kib gov) => 0)
          (check (thought-two-tier-slab-governor-cow-reclamations gov) => 1)
          (check (fx= (thought-ternary-cut-state-emuu-reclaimed-tokens folded) 19) => #t))))

    ;; ------------------------------------------------------------------------
    ;; 8. 5-Lane 256-Bit FWHT Shared Multi-Tenant A/B Capsule Pool (`bts8b`)
    ;; ------------------------------------------------------------------------
    (test-case "5-Lane FWHT shared A/B capsule pool enforces Dual-Anchor, Autonomy Firewall, shrink & cone invalidation"
      (let* ((spec1 (make-ascent-think-spec
                      '() '((within certified_bound)) '((nonzero zero))
                      '((denom nonzero true) (bound certified_bound 152KiB))))
             (spec2 (make-ascent-think-spec
                      '() '((ready verified_ready)) '((nonzero zero))
                      '((gate verified_ready ok))))
             (doc1  "thought {\n  hole g1 = [root] : solved(\"denom:nonzero:true\");\n  hole g4 = [g1] : solved(\"bound:within:152KiB\");\n  goal g5 = [g1, g4];\n}")
             (doc2  "thought {\n  hole g1 = [root] : solved(\"gate:ready:ok\");\n  goal g2 = [g1];\n}")
             (pool  (create-thought-fwht-shared-capsule-pool 32 1 1)))
        (let-values (((_ok1 _r1 cap1-raw) (export-certified-thought-lemma-capsule doc1 spec1 min-logit-margin-milli: 52))
                     ((_ok2 _r2 cap2-raw) (export-certified-thought-lemma-capsule doc2 spec2 min-logit-margin-milli: 48)))
          (let* ((cap1 (:- cap1-raw thought-certified-lemma-capsule))
                 (cap2 (:- cap2-raw thought-certified-lemma-capsule))
                 ;; Publish cap1 on cone #b0010 (spec-complete=#t) and cap2 as intent-open (spec-complete=#f, cone #b0100)
                 (s1   (fwht-capsule-pool-publish!
                         pool cap1 spec1
                         feature-tokens: '(denom nonzero bound 152KiB alpha beta gamma delta)
                         footprint-mask: #b0010
                         spec-complete?: #t
                         trust-radius: 16))
                 (s2   (fwht-capsule-pool-publish!
                         pool cap2 spec2
                         feature-tokens: '(gate ready ok)
                         footprint-mask: #b0100
                         spec-complete?: #f
                         trust-radius: 16)))
            (check (fx>= s1 0) => #t)
            (check (fx>= s2 0) => #t)
            ;; Autonomy Firewall: `intent-open` (`spec-complete? = #f`) MUST NOT silently short-circuit!
            (let ((p-open (fwht-capsule-pool-probe! pool spec2 'g2 feature-tokens: '(gate ready ok))))
              (check (thought-fwht-pool-probe-verdict-status p-open) => 'intent-open-blocked))
            ;; Near-neighbor Tenant B (`d_FWHT <= 16`) hits `cap1` and graduates after 3 clean hits!
            (let* ((nb-toks '(denom nonzero bound 152KiB alpha beta gamma delta tenantB))
                   (h1 (fwht-capsule-pool-probe! pool spec1 'g5 feature-tokens: nb-toks))
                   (h2 (fwht-capsule-pool-probe! pool spec1 'g5 feature-tokens: nb-toks))
                   (h3 (fwht-capsule-pool-probe! pool spec1 'g5 feature-tokens: nb-toks))
                   (d-nb (thought-fwht-pool-probe-verdict-fwht-dist h3)))
              (check (thought-fwht-pool-probe-verdict-status h1) => 'hit-zero-rereason)
              (check (fx<= d-nb 16) => #t)
              (check (eq? (thought-fwht-pool-probe-verdict-grad-state h3) 'graduated-evict-residual) => #t)
              ;; Counterexample at `delta = max(1, d-nb)` shrinks trustRadius monotonically to `delta - 1`!
              (when (fx> d-nb 0)
                (let ((new-r (fwht-capsule-pool-record-counterexample! pool s1 d-nb)))
                  (check (fx< new-r d-nb) => #t)
                  ;; Neighbor at `d-nb` is now blocked, while exact Tenant A (`d_FWHT == 0`) STILL hits!
                  (check (thought-fwht-pool-probe-verdict-status
                           (fwht-capsule-pool-probe! pool spec1 'g5 feature-tokens: nb-toks))
                         => 'miss)
                  (check (thought-fwht-pool-probe-verdict-status
                           (fwht-capsule-pool-probe!
                             pool spec1 'g5
                             feature-tokens: '(denom nonzero bound 152KiB alpha beta gamma delta)))
                         => 'hit-zero-rereason))))
            ;; Surgical Causal-Cone Invalidation: dirty mask `#b1000` spares `#b0010`, while `#b0010` revokes `s1`!
            (check (fwht-capsule-pool-invalidate-cone! pool #b1000) => 0)
            (check (thought-fwht-pool-probe-verdict-status
                     (fwht-capsule-pool-probe!
                       pool spec1 'g5
                       feature-tokens: '(denom nonzero bound 152KiB alpha beta gamma delta)))
                   => 'hit-zero-rereason)
            (check (fx>= (fwht-capsule-pool-invalidate-cone! pool #b0010) 1) => #t)
            (check (thought-fwht-pool-probe-verdict-status
                     (fwht-capsule-pool-probe!
                       pool spec1 'g5
                       feature-tokens: '(denom nonzero bound 152KiB alpha beta gamma delta)))
                   => 'miss)))))

    ;; ------------------------------------------------------------------------
    ;; 9. 120Hz `FrameQuantumBank` Preemptive `ContinuationBatch` Driver (`bts8c`)
    ;; ------------------------------------------------------------------------
    (test-case "120Hz FrameQuantumBank preempts SRFI-226 strata, isolates fg/bg & aborts R1-Hard tails"
      (let* ((spec   (make-ascent-think-spec
                       '() '((within certified_bound)) '((nonzero zero))
                       '((denom nonzero true) (bound certified_bound 152KiB))))
             (holes0 (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'pending "")
                           (make-thought-ast-hole 'g4 '(g1)   2 #f 0 0 'pending "")))
             (doc-s  "thought {\n  hole g1 = [root] : solved(\"denom:nonzero:true\");\n  hole g4 = [g1] : solved(\"bound:within:152KiB\");\n  goal g5 = [g1, g4];\n}")
             (emmu   (make-short-circuit-emmu-instance "vsync-pbt-emmu" 32))
             (pool   (create-thought-fwht-shared-capsule-pool 32 1 1))
             (bank   (frame-quantum-bank-create))
             (sched  (make-wave-scheduler-state))
             (lv     (list (make-f32vector 16 0.05) (make-f32vector 16 0.04)))
             (rp     (make-thought-hole-risk-profile 'g4 0.994 0.003 65)))
        (let-values (((doc0 spanned)
                      (render-thought-graph-ast-document holes0 'g5 '(g1 g4)))
                     ((_okc _rc cap-raw)
                      (export-certified-thought-lemma-capsule doc-s spec min-logit-margin-milli: 52)))
          (let* ((cap     (:- cap-raw thought-certified-lemma-capsule))
                 (bg-cand (list (make-epistemic-draft-slot-candidate
                                  0 doc0 spanned spec
                                  (make-thought-ternary-cut-root 16 4 0 1 0) 1 cap)))
                 (chunks  (list "thought {\n  hole g1 = [root] : solved(\"denom:nonzero:true\");\n"
                                "  hole g4 = [g1] : solved(\"bound:within:152KiB\");\n  goal g5 = [g1, g4];\n}"))
                 (task0   (create-vsync-epistemic-slot-task
                            0
                            (create-epistemic-decode-transducer
                              spec 'g5 doc0 meta-holes: spanned emmu-opt: emmu emmu-slot: 0)
                            chunks
                            feature-tokens: '(denom nonzero bound 152KiB)
                            chunk-dirty-toks: 36
                            lemma-vecs: lv
                            risk-profile-opt: rp)))
            ;; Tick 1: Foreground active (1 chunk remaining -> parked via SRFI-226 `.capture-tail!`),
            ;; so background speculative batch MUST be denied (`bg-used-us == 0`, `ui-headroom >= 4333`)!
            (let ((t1 (run-vsync-frame-epistemic-continuation-tick!
                        bank sched (list task0)
                        fwht-pool-opt: pool
                        bg-spec-candidates: bg-cand
                        req-slice-us: 1200
                        emmu-opt: emmu)))
              (check (vsync-frame-tick-report-fg-used-us t1) => 1200)
              (check (vsync-frame-tick-report-bg-used-us t1) => 0)
              (check (vsync-frame-tick-report-bg-spec-batch-ran? t1) => #f)
              (check (fx>= (vsync-frame-tick-report-ui-headroom-us t1) 4333) => #t)
              (check (vsync-frame-tick-report-fg-slots-parked-delimited t1) => 1)
              (check (layer-continuation-handle? (vsync-epistemic-slot-task-parked-cont-opt task0)) => #t))

            ;; Tick 2: Resumes one-shot SRFI-226 continuation handle!
            (let ((t2 (run-vsync-frame-epistemic-continuation-tick!
                        bank sched (list task0)
                        fwht-pool-opt: pool
                        host-pressure: 1
                        bg-spec-candidates: bg-cand
                        req-slice-us: 1200
                        emmu-opt: emmu)))
              (check (vsync-epistemic-slot-task-parked-cont-opt task0) => #f)
              ;; Even under `host-pressure: 1`, background gets `0 us`!
              (check (vsync-frame-tick-report-bg-used-us t2) => 0))

            ;; Tick 3: Finishes second chunk -> R1-Hard `</think>` triggers `.abort-wave!` (`fg-strata-aborted-r1 == 1`),
            ;; AND calm frame (`host-pressure: 0`, 0 fg remaining) admits background speculative batch!
            (let ((t3 (run-vsync-frame-epistemic-continuation-tick!
                        bank sched (list task0)
                        fwht-pool-opt: pool
                        host-pressure: 0
                        bg-spec-candidates: bg-cand
                        req-slice-us: 1200
                        emmu-opt: emmu)))
              (check (vsync-epistemic-slot-task-completed? task0) => #t)
              (check (vsync-frame-tick-report-fg-strata-aborted-r1 t3) => 1)
              (check (vsync-frame-tick-report-bg-spec-batch-ran? t3) => #t)
              (check (fx> (vsync-frame-tick-report-bg-used-us t3) 0) => #t)
              (check (fx>= (vsync-frame-tick-report-ui-headroom-us t3) 4333) => #t))))

      (let ((rows (benchmark-vsync-frame-continuation-regimes)))
        (check (length rows) => 4)
        (let ((r-full (list-ref rows 3)))
          (check (vsync-continuation-bench-row-vsync-dropped-frames r-full) => 0)
          (check (vsync-continuation-bench-row-max-slice-us r-full) => 0)
          (check (vsync-continuation-bench-row-min-ui-headroom-us r-full) => 8333)
          (check (fx>= (vsync-continuation-bench-row-min-ui-headroom-us r-full) 4333) => #t)
          (check (fx<= (vsync-continuation-bench-row-peak-slc-kib r-full) +wy-tier1-slc-cap-kib+) => #t))))))))
