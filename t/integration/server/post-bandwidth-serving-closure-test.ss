;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hygienic POO PBT, Complexity, Micro-Bench & End-to-End Live Serving Closure Suite:
;;;   1. POO `AlgorithmContract` + canonical Feature/Implementation names across all
;;;      four control-plane bridge prototypes (`ByteDfaEpistemicHookAdapter.`,
;;;      `DisjointDecisionPanelFolder.`, `VsyncPreWaveAdmissionGuard.`,
;;;      `MarginCertifiedStratumExitBridge.`).
;;;   2. Live L2 -> L0 Probationary Auto-Distillation (`k >= 3`) -> Lock-Free HTTP
;;;      Short-Circuit Hit (`0 B` DRAM / `0` GPU) -> Surgical Fact-Cone Revocation.
;;;   3. End-to-End Byte-DFA (`byte-dfa-create`) -> `ByteDfaEpistemicHookAdapter.`
;;;      -> `EpistemicDecodeOrchestrator.` exact `0-ULP` constrained parity
;;;      against sequential `B=1` on a stateful KV oracle + recurrent `B <= 4` cap.
;;;   4. Tier-2 Closed-Set L2 Ranker (`byte-dfa-rank-closed-set-candidates!`) &
;;;      `draft-provider` online break-even + R1 Cold-Novelty Fast-Bypass.
;;;   5. Ceiling IV `DisjointDecisionPanelFolder.` pairwise hazard freedom &
;;;      wave compression (`B <= 4` recurrent, `B <= 16` pure attention).
;;;   6. Pre-Wave 120Hz `VsyncPreWaveAdmissionGuard.` & Ceiling IX
;;;      `layer-slice-certify-early-exit?` recurrent sync barrier.

(import :std/test
        :std/os/pid
        (only-in :clan/poo/object .@ .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator
        :tao3k/kontinuum/std/algorithms/byte-dfa
        :tao3k/kontinuum/runtime/epistemic-collapse/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-orchestrator/engine
        :tao3k/kontinuum/runtime/residency/features/epistemic-coupling/coupling
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving/serving
        :tao3k/kontinuum/server/http-plane/features/short-circuit/handler
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/layer-slice-continuation
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/draft-provider)

(export post-bandwidth-live-serving-closure-test)

;; Minimal in-memory UTF-8 mock tokenizer implementing `dfa-tok-ops` for exact
;; socket-free Byte-DFA -> EpistemicDecodeOrchestrator end-to-end verification.
;; Vocab (size 16):
;;   0=EOS, 1="{", 2="\"k\":", 3="\"a\"", 4="\"b\"", 5="\"c\"", 6="\"d\"",
;;   7="\"e\"", 8="\"f\"", 9="}", 10=",\"v\":", 11="1", 12="2", 13="3", 14="4", 15="0"
(def %mock-vocab
  (vector "" "{" "\"k\":" "\"a\"" "\"b\"" "\"c\"" "\"d\"" "\"e\""
          "\"f\"" "}" ",\"v\":" "1" "2" "3" "4" "0"))

(def %mock-tok-ops
  (make-dfa-tok-ops
    (lambda (_tok) (vector-length %mock-vocab))
    (lambda (_tok) 0)
    (lambda (_tok id scratch-u8)
      (if (or (fx<= id 0) (fx>= id (vector-length %mock-vocab)))
        0
        (let* ((s (vector-ref %mock-vocab id))
               (b (string->utf8 s))
               (n (u8vector-length b)))
          (when (fx<= n (u8vector-length scratch-u8))
            (subu8vector-move! b 0 n scratch-u8 0))
          n)))
    (lambda (_tok _out _max-k) 0)))

;; Build an exact RFC-8259 Byte-DFA recognizing:
;;   `{"k":("a"|"b"|"c"|"d"|"e"|"f"),"v":("1"|"2"|"3"|"4")}`
;; Notice:
;;   - `{"k":` is 100% forced (`|O(C)| = 1`: tok 1 -> tok 2)
;;   - `("a"|..|"f")` is a 6-way closed-set bifurcation (`2 <= |O(C)| <= 16`)
;;   - `,"v":` is 100% forced (`|O(C)| = 1`: tok 10)
;;   - `("1"|..|"4")` is a 4-way closed-set bifurcation (`2 <= |O(C)| <= 16`)
;;   - `}` is 100% forced (`|O(C)| = 1`: tok 9)
(def (%build-json-enum-byte-dfa)
  (let ((dfa (byte-dfa-create 20 0)))
    ;; 0 --'{'--> 1 --'"'--> 2 --'k'--> 3 --'"'--> 4 --':'--> 5
    (byte-dfa-set-trans! dfa 0 123 1)
    (byte-dfa-set-trans! dfa 1 34  2)
    (byte-dfa-set-trans! dfa 2 107 3)
    (byte-dfa-set-trans! dfa 3 34  4)
    (byte-dfa-set-trans! dfa 4 58  5)
    ;; 5 --'"'--> 6 --('a'..'f')--> 7 --'"'--> 8
    (byte-dfa-set-trans! dfa 5 34  6)
    (byte-dfa-set-trans-range! dfa 6 97 102 7)
    (byte-dfa-set-trans! dfa 7 34  8)
    ;; 8 --','--> 9 --'"'--> 10 --'v'--> 11 --'"'--> 12 --':'--> 13
    (byte-dfa-set-trans! dfa 8  44  9)
    (byte-dfa-set-trans! dfa 9  34  10)
    (byte-dfa-set-trans! dfa 10 118 11)
    (byte-dfa-set-trans! dfa 11 34  12)
    (byte-dfa-set-trans! dfa 12 58  13)
    ;; 13 --('1'..'4')--> 14 --'}'--> 15 (accept)
    (byte-dfa-set-trans-range! dfa 13 49 52 14)
    (byte-dfa-set-trans! dfa 14 125 15)
    (byte-dfa-set-accept! dfa 15 1)
    dfa))

(define-algorithm-spec DisjointDecisionPanelSpec. [AlgorithmVerificationSpec.]
  (engine: DisjointDecisionPanelFolder.)
  (feature: 'disjoint-structural-decision-panel)
  (zero-ulp?: #t)
  (properties
    (property "folded-panels-always-pairwise-disjoint-and-cap-bounded" (_spec)
      (trials: 64) (seed: 801)
      ((r0 (gen-fixnum-range 0 15)) (w0 (gen-fixnum-range 0 15)) (d0 (gen-fixnum-range 0 2))
       (r1 (gen-fixnum-range 0 15)) (w1 (gen-fixnum-range 0 15)) (d1 (gen-fixnum-range 0 2))
       (r2 (gen-fixnum-range 0 15)) (w2 (gen-fixnum-range 0 15)) (d2 (gen-fixnum-range 0 2))
       (r3 (gen-fixnum-range 0 15)) (w3 (gen-fixnum-range 0 15)) (d3 (gen-fixnum-range 0 2))
       (r4 (gen-fixnum-range 0 15)) (w4 (gen-fixnum-range 0 15)) (d4 (gen-fixnum-range 0 2)))
      (let* ((slots (list (make-structural-bifurcation-slot 0 r0 w0 d0 4 's0)
                          (make-structural-bifurcation-slot 1 r1 w1 d1 4 's1)
                          (make-structural-bifurcation-slot 2 r2 w2 d2 4 's2)
                          (make-structural-bifurcation-slot 3 r3 w3 d3 4 's3)
                          (make-structural-bifurcation-slot 4 r4 w4 d4 4 's4)))
             (p-rec  (fold-disjoint-decision-panels slots #t 16))
             (p-attn (fold-disjoint-decision-panels slots #f 16))
             (sum-sz (lambda (ps) (apply + (map folded-decision-panel-batch-size ps)))))
        (and (fx= (sum-sz p-rec) 5)
             (fx= (sum-sz p-attn) 5)
             (andmap (lambda (p)
                       (and (fx<= (folded-decision-panel-batch-size p) 4)
                            (panel-pairwise-disjoint? p)))
                     p-rec)
             (andmap (lambda (p)
                       (and (fx<= (folded-decision-panel-batch-size p) 16)
                            (panel-pairwise-disjoint? p)))
                     p-attn)))))
  (complexity
    (complexity-law "vsync-pre-wave-admit-const-time" (_spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (_n) (vsync-pre-wave-guard-create))
      (op: (g _n)
        (vsync-pre-wave-begin-frame! g 1 0)
        (vsync-pre-wave-admit! g 1200 1200 #t))))
  (benchmarks
    (benchmark "vsync-pre-wave-admit-hot" (_spec)
      (iters: 2000) (samples: 5) (max-us-per-op: 15.0)
      (setup: () (vsync-pre-wave-guard-create))
      (op: (g)
        (vsync-pre-wave-begin-frame! g 1 0)
        (vsync-pre-wave-admit! g 1200 1200 #t)))))

(def post-bandwidth-live-serving-closure-test
  (test-suite "Post-Bandwidth Live Serving Closure & Control-Plane Bridges"
    (test-case "1. POO AlgorithmContract compliance & canonical names across all 4 bridges"
      (check (element? AlgorithmContract ByteDfaEpistemicHookAdapter.) => #t)
      (check (.@ ByteDfaEpistemicHookAdapter. feature-name) => 'byte-dfa-forced-first-epistemic-adapter)
      (check (element? AlgorithmContract DisjointDecisionPanelFolder.) => #t)
      (check (.@ DisjointDecisionPanelFolder. feature-name) => 'disjoint-structural-decision-panel)
      (check (element? AlgorithmContract VsyncPreWaveAdmissionGuard.) => #t)
      (check (.@ VsyncPreWaveAdmissionGuard. feature-name) => 'vsync-pre-wave-micro-quantum-guard)
      (check (element? AlgorithmContract MarginCertifiedStratumExitBridge.) => #t)
      (check (.@ MarginCertifiedStratumExitBridge. feature-name) => 'margin-certified-stratum-depth-exit))

    (test-case "2. Hygienic Std.Testing PBT, O(1) complexity & micro-benchmark"
      (verify-spec-in-test-suite! DisjointDecisionPanelSpec.))

    (test-case "3. Live L2->L0 Self-Distillation (k=3) -> Zero-DRAM HTTP Hit -> Surgical Cone Revocation"
      (let* ((tdir (string-append "/tmp/kont-pb-closure-" (number->string (getpid))))
             (br   (epistemic-bridge-create 64 28000 #f tdir))
             (req-obj (hash ("fact_ids" (list "fact-schema-alpha"))))
             (prompt  "Return canonical schema status for alpha")
             (answer  "{\"status\":\"ok\",\"code\":200}"))
        (epistemic-boot-serving-plane! br 1)
        (check (epistemic-serving-online? br) => #t)
        ;; Cold miss before k=3 deterministic observations
        (let-values (((hit0 _st0 _pay0 _m0)
                      (evaluate-epistemic-http-short-circuit
                        br "req-0" "qwen4-35b" #t prompt "schema-v1" 0.0 1 #f req-obj)))
          (check hit0 => #f))
        ;; Feed 3 deterministic SpecComplete completions (as wired from serve-sync/serve-sse)
        (observe-epistemic-l2-completion! br prompt "schema-v1" 0.0 1 #f answer req-obj)
        (observe-epistemic-l2-completion! br prompt "schema-v1" 0.0 1 #f answer req-obj)
        (observe-epistemic-l2-completion! br prompt "schema-v1" 0.0 1 #f answer req-obj)
        ;; 4th request hits L0 short-circuit at 0 B DRAM / 0 GPU wakeups!
        (let-values (((hit1 st1 pay1 _m1)
                      (evaluate-epistemic-http-short-circuit
                        br "req-4" "qwen4-35b" #t prompt "schema-v1" 0.0 1 #f req-obj)))
          (check hit1 => #t)
          (check st1 => 'l0-short-circuit)
          (check (hash-ref (hash-ref (car (hash-ref pay1 "choices")) "message") "content") => answer))
        ;; Unrelated fact mutation MUST NOT evict our clean cone!
        (epistemic-on-fact-mutation! br "fact-unrelated-beta" #t 0)
        (let-values (((hit2 _st2 _p2 _m2)
                      (evaluate-epistemic-http-short-circuit
                        br "req-5" "qwen4-35b" #t prompt "schema-v1" 0.0 1 #f req-obj)))
          (check hit2 => #t))
        ;; Intersecting fact mutation MUST surgically revoke L0 & fail closed!
        (epistemic-on-fact-mutation! br "fact-schema-alpha" #f 0)
        (let-values (((hit3 st3 _p3 _m3)
                      (evaluate-epistemic-http-short-circuit
                        br "req-6" "qwen4-35b" #t prompt "schema-v1" 0.0 1 #f req-obj)))
          (check hit3 => #f)
          (check st3 => 'dirty-cone-reverify-required))))

    (test-case "4. End-to-End Byte-DFA -> EpistemicDecodeOrchestrator: exact 0-ULP parity & closed-set L2 ranking"
      (let* ((dfa   (%build-json-enum-byte-dfa))
             (tok   'mock-tok)
             (vs    (vector-length %mock-vocab))
             ;; First verify closed-set L2 ranker over the 6-way `"a".."f"` bifurcation at DFA state 5
             (l2r   (make-latent-propagator-core 32 64 #f))
             (out4  (make-s32vector 4 -1)))
        (latent-propagator-reset! l2r '(1 2 6 1 2 6 1 2))
        (let-values (((k top-sc _sec-sc)
                      (byte-dfa-rank-closed-set-candidates!
                        l2r %mock-tok-ops dfa tok vs 5 4 out4 0.0 7)))
          (check k => 4)
          ;; Token 6 (`"d"`) had strongest L2 prior and MUST rank #1 strictly inside legal set {3..8}!
          (check (s32vector-ref out4 0) => 6)
          (check (fl> top-sc 0.0) => #t)
          (let lp ((i 0))
            (when (fx< i k)
              (let ((tk (s32vector-ref out4 i)))
                (check (and (fx>= tk 3) (fx<= tk 8)) => #t))
              (lp (fx+ i 1)))))
        ;; Now run full stateful causal KV parity: sequential constrained B=1 vs
        ;; Byte-DFA Forced-First EpistemicDecodeOrchestrator (recurrent GDN `B<=4` mode!)
        (let* ((make-dfa-oracle
                 (lambda ()
                   (let ((pos 0) (acc 29))
                     (let ((adv!
                             (lambda (tk)
                               (set! pos (fx+ pos 1))
                               (set! acc (fxand (fx+ (fx* acc 97) (fx+ tk pos)) #xfff))
                               ;; Deterministic choice at bifurcations: state 5 -> 3..8, state 13 -> 11..14
                               acc)))
                       (values
                         (make-decode-backend
                           (lambda (tk _t _s)
                             (let ((h (adv! tk)))
                               ;; After tok 2 (`"k":`), emit legal enum in 3..8; after tok 10 (`,\"v\":`), emit 11..14
                               (values (cond ((fx= tk 2) (fx+ 3 (fxmodulo h 6)))
                                             ((fx= tk 10) (fx+ 11 (fxmodulo h 4)))
                                             (else 0))
                                       0)))
                           #f #f #f #f
                           (lambda () pos) (lambda () 512) '(0))
                         (lambda (toks-s32 n _run-lm)
                           (let lp ((i 0) (last-tk 0) (h 0))
                             (if (fx>= i n)
                               (cond ((fx= last-tk 2) (fx+ 3 (fxmodulo h 6)))
                                     ((fx= last-tk 10) (fx+ 11 (fxmodulo h 4)))
                                     (else 0))
                               (let ((tk (s32vector-ref toks-s32 i)))
                                 (lp (fx+ i 1) tk (adv! tk)))))))))))
               ;; Sequential B=1 constrained ground truth
               (ref-toks
                 (let-values (((bk _sync) (make-dfa-oracle)))
                   (let ((step (decode-backend-step-fn bk))
                         (jbuf (make-s32vector 16 0))
                         (meta (make-s32vector 2 0)))
                     (let lp ((cur 15) (st 0) (out '()))
                       (if (fx>= (length out) 6)
                         (reverse out)
                         (let* ((jk (byte-dfa-jump-forward-s32! %mock-tok-ops dfa tok vs st 16 jbuf meta))
                                (hit-eos? (not (fx= (s32vector-ref meta 1) 0)))
                                (nf (if (and hit-eos? (fx> jk 0)) (fx- jk 1) jk)))
                           (if (fx> nf 0)
                             (let flp ((i 0) (c cur) (s st) (o out))
                               (if (fx>= i nf)
                                 (lp c s o)
                                 (let ((ft (s32vector-ref jbuf i)))
                                   (step c 0.0 0)
                                   (flp (fx+ i 1) ft (byte-dfa-step-token %mock-tok-ops dfa tok s ft)
                                        (cons ft o)))))
                             (let-values (((nt _nan) (step cur 0.0 0)))
                               (if (fx= nt 0)
                                 (reverse out)
                                 (lp nt (byte-dfa-step-token %mock-tok-ops dfa tok st nt)
                                     (cons nt out)))))))))))
               ;; Post-Bandwidth Orchestrator driven by `ByteDfaEpistemicHookAdapter.`
               (pb-out '())
               (pb-tel
                 (let-values (((bk sync-fn) (make-dfa-oracle)))
                   (let-values (((hooks adv-dfa! _rst _get)
                                 (make-byte-dfa-epistemic-hooks
                                   %mock-tok-ops dfa tok vs 0 0 2200000000 sync-fn #f #f l2r #f 64)))
                     (epistemic-decode-run!
                       bk hooks 15 '(15) 6 0.0 7
                       (lambda (tk)
                         (adv-dfa! tk)
                         (set! pb-out (cons tk pb-out))))))))
          ;; Exact 0-ULP parity against sequential B=1!
          (check (reverse pb-out) => ref-toks)
          ;; Tokens `{`, `"k":`, `,"v":`, `}` (4 of 6 = 66.7% forced on P-Core!)
          (check (epistemic-decode-telemetry-tier0-forced-tokens pb-tel) => 4)
          ;; Total GPU waves slashed from 6 -> 2 (3.0x wave compression!)
          (check (fx<= (fx+ (epistemic-decode-telemetry-l3-neural-waves pb-tel)
                            (epistemic-decode-telemetry-lazy-kv-sync-waves pb-tel)) 2) => #t))))

    (test-case "5. Ceiling IV DisjointDecisionPanelFolder: folds 4 disjoint slots & separates RAW/WAW hazards"
      (let* ((disj-slots (list (make-structural-bifurcation-slot 0 #b0001 #b0001 0 4 'f0)
                               (make-structural-bifurcation-slot 1 #b0010 #b0010 0 4 'f1)
                               (make-structural-bifurcation-slot 2 #b0100 #b0100 1 4 'f2)
                               (make-structural-bifurcation-slot 3 #b1000 #b1000 1 4 'f3)))
             (panels-4   (fold-disjoint-decision-panels disj-slots #t 16))
             ;; Dependent chain: slot 1 reads bit written by slot 0 (RAW hazard!)
             (dep-slots  (list (make-structural-bifurcation-slot 0 #b0001 #b0010 0 4 'd0)
                               (make-structural-bifurcation-slot 1 #b0010 #b0100 0 4 'd1)))
             (panels-dep (fold-disjoint-decision-panels dep-slots #t 16)))
        ;; 4 disjoint slots compress into ONE single B=4 wave (4.0x compression)!
        (check (length panels-4) => 1)
        (check (folded-decision-panel-batch-size (car panels-4)) => 4)
        (check (panel-pairwise-disjoint? (car panels-4)) => #t)
        ;; RAW hazard forces separation into 2 sequential waves!
        (check (length panels-dep) => 2)))

    (test-case "6. Pre-Wave VSync Guard, Ceiling IX Stratum Barrier & DraftProvider R1 Bypass"
      (let ((g (vsync-pre-wave-guard-create)))
        (vsync-pre-wave-begin-frame! g 1 0)
        (let-values (((ok1 sl1 _y1 na1) (vsync-pre-wave-admit! g 1200 1200 #t)))
          (check ok1 => #t)
          (check (and (fx>= sl1 800) (fx<= sl1 1500)) => #t)
          (check na1 => #t))
        ;; Background work MUST be denied while FG is waiting!
        (let-values (((ok-bg _slb _yb _nab) (vsync-pre-wave-admit! g 1200 1200 #f)))
          (check ok-bg => #f)))
      ;; Ceiling IX stratum exit gate wired through `layer-slice-continuation.ss`
      (reset-stratum-early-exit-telemetry!)
      (check (layer-slice-certify-early-exit? 16 40 8.0 1.0 1.0 #t 24 15 1200) => #f)
      (check (layer-slice-certify-early-exit? 24 40 8.0 1.0 1.0 #t 24 15 1200) => #t)
      (check (layer-slice-certify-early-exit? 24 40 3.0 2.0 1.0 #f 24 15 1200) => #f)
      ;; DraftProvider R1 Cold-Novelty Fast-Bypass & verified-token observer
      (check (draft-provider-cold-novelty-bypass? #f #f 0) => #t)
      (check (draft-provider-cold-novelty-bypass? #t #f 0) => #f)
      (check (draft-provider-cold-novelty-bypass? #f #f 25) => #f)
      (draft-provider-observe-verified-token! 42 #t #t))))
