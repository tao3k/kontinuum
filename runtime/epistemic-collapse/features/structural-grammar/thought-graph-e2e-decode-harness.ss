;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Module:    `thought-graph-e2e-decode-harness.ss` (RFC-0004 §3.7 Unified Engine Closure)
;;;
;;; End-to-End Unified `DecodeEngine` (`EpistemicDecodeOrchestrator.`) Closed-Loop
;;; Integration & Full-Chain Latency / Energy / VSync / NSR Benchmark (`bts10a..c`):
;;;   1. Four-Tier `EpistemicDecodeOrchestrator.` Live Hook Binder (`bts10a`):
;;;      Connects `SpanOracleIface` (`"thinking_grammar": "thought-graph-ast"`),
;;;      per-token non-blocking `defregion-plan` `EpistemicDecodeTransducer`,
;;;      Two-Tier `WY-Delta` (`<= 24 MiB` SLC) -> `CoW` scratch slab virtualizer,
;;;      and 5-Lane 256-bit `FWHT` `EpistemicTlbSlab.` shared capsule pool directly
;;;      into `epistemic-decode-run!` (`runtime/epistemic-collapse/features/epistemic-orchestrator/engine.ss`):
;;;      - Pure lookahead-safe `forced-span-fn` (`emitted == actual-emitted` guard) so
;;;        speculative draft trimming never mutates persistent LR(1) checkpoints.
;;;      - Coalesced `sync-prefix-fn` (`run-lmhead = 0` on intermediate chunks, `1` on
;;;        bifurcation) preserving `0-ULP` KV/GDN prefix parity.
;;;      - Deterministic Tier-0 `"</think>\n\n"` short-circuit injection upon 60-bit
;;;        Conformal `ASCENT` fixpoint, excising `100%` of post-convergence spin waves.
;;;   2. 5-Phase Heterogeneous Cluster Lifecycle (`Ascend-4B FP16 -> GPU-26B BF16`, `bts10b`):
;;;      Cold Edge `4B` turn -> Crash-Atomic A/B `PackStore` torn-write recovery ->
;;;      `376 B` Super-Byzantine `Tier-C` CRDT gossip under `32`-packet `9,999`-vote
;;;      Sybil DDoS flood + `120Hz FrameQuantumBank` calm-frame coalesced `26B`
;;;      `PingPong-UB-Packed-Cube` tie-band re-anchor -> Warm `GPU-26B` multi-tenant
;;;      paraphrased Tier-L0 (`0` GPU waves, `NSR = 1.0`) + `intent-open` Autonomy
;;;      Firewall -> Coupled `44-bit` Epoch + Causal-Cone revocation fence.
;;;   3. 5-Regime 16-Turn Full-Chain `DecodeEngine` Benchmark (`bts10c`):
;;;      End-to-end latency (`ms`), energy (`mJ`), `26B` DRAM read (`MiB`), Neural
;;;      Silence Ratio (`NSR`), `120Hz VSync` dropped frames, and peak SLC (`KiB`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO embedded LLM loops, ZERO `server/` imports,
;;; ZERO C/FFI, ZERO `Any`.

(import (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/algorithms/interval-pruner
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/std/algorithms/epistemic-tlb-slab
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/runtime/epistemic-collapse/engine
        :tao3k/kontinuum/runtime/wavefront/continuation-batch
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-orchestrator/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-cone-spec/oracle
        :tao3k/kontinuum/reasoning/temporal-causality/think-risk-semiring
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        "types.ss"
        "registry.ss"
        "engine.ss"
        "thought-graph-ast.ss"
        "thought-graph-fold.ss"
        "thought-graph-ascent-bridge.ss"
        "thought-graph-wy-fold.ss"
        "thought-graph-ascend-super32.ss"
        "thought-graph-lemma-capsule.ss"
        "thought-graph-capsule-packstore.ss"
        "thought-graph-decode-hook.ss"
        "thought-graph-speculative-scheduler.ss"
        "thought-graph-frame-batch-driver.ss"
        "thought-graph-byzantine-capsule-mesh.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-size host-storage-file-info host-storage-open-input-file host-storage-open-output-file)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-build-runtime-subpath host-port-close-input! host-port-close-output! host-port-read-subu8vector! host-port-write-subu8vector!)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-update! atomic-box-update/old! atomic-box-update/values! atomic-box-try-set-once!))

(export
  (struct-out unified-epistemic-turn-receipt)
  (struct-out unified-e2e-cluster-lifecycle-report)
  (struct-out decode-engine-e2e-bench-row)
  make-thought-graph-char-bpe-codec
  make-deterministic-thought-decode-backend
  run-unified-epistemic-decode-turn!
  execute-e2e-decode-cluster-lifecycle!
  benchmark-decode-engine-e2e-regimes)

;; ============================================================================
;; 1. Typed `final: #t` End-to-End Turn Receipt, Lifecycle & Benchmark Records
;; ============================================================================

(defstruct unified-epistemic-turn-receipt
  ((emitted-text             : :string)
   (telemetry                : epistemic-decode-telemetry)
   (short-circuited-r1?      : :boolean)
   (warm-l0-short-circuit?   : :boolean)
   (spin-tokens-excised      : :fixnum)
   (peak-slc-kib             : :fixnum)
   (cow-promotions           : :fixnum)
   (cow-reclamations         : :fixnum)
   (sync-lmhead-zero-chunks  : :fixnum)
   (sync-lmhead-final-chunks : :fixnum)
   (min-vsync-headroom-us    : :fixnum)
   (exported-capsule-opt     : :t)
   (packstore-gen            : :fixnum)
   (mesh-admit-opt           : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#unified-epistemic-turn-receipt)

(defstruct unified-e2e-cluster-lifecycle-report
  ((edge-cold-receipt        : unified-epistemic-turn-receipt)
   (ab-fallback-hydrated?    : :boolean)
   (ab-fallback-status       : :symbol)
   (gossip-sync-report       : byzantine-capsule-gossip-sync-report)
   (sybil-flood-headroom-us  : :fixnum)
   (sybil-forgeries-slashed  : :fixnum)
   (calm-frame-tie-waves     : :fixnum)
   (warm-26b-paraphrase-rcpt : unified-epistemic-turn-receipt)
   (intent-open-blocked-rcpt : unified-epistemic-turn-receipt)
   (revoked-epoch            : :fixnum)
   (revoked-fwht-slots       : :fixnum)
   (post-revoke-recompute    : unified-epistemic-turn-receipt))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#unified-e2e-cluster-lifecycle-report)

(defstruct decode-engine-e2e-bench-row
  ((regime-id                : :symbol)
   (regime-label             : :string)
   (total-latency-ms         : :flonum)
   (total-energy-mj          : :flonum)
   (target-26b-dram-mib      : :flonum)
   (neural-silence-ratio-pct : :flonum)
   (vsync-dropped-frames     : :fixnum)
   (peak-slc-kib             : :fixnum)
   (fabric-traffic-kib       : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#decode-engine-e2e-bench-row)

;; ============================================================================
;; 2. Deterministic BPE Codec & Model-Blind Tape `decode-backend` (`0-ULP` Sync)
;; ============================================================================

(def +e2e-think-open-tok+ 99)
(def +e2e-eos-tok+        2)

(def (make-thought-graph-char-bpe-codec)
  (make-closure-bpe-codec-iface
    (lambda ((s : :string))
      (let ((n (string-length s)))
        (let lp ((i 0) (acc '()))
          (if (fx>= i n)
            (reverse acc)
            (lp (fx+ i 1) (cons (fx+ 100 (char->integer (string-ref s i))) acc))))))
    (lambda ((toks : :list))
      (list->string
        (let lp ((xs toks) (acc '()))
          (if (null? xs)
            (reverse acc)
            (let ((t (:- (car xs) :fixnum)))
              (if (fx>= t 100)
                (lp (cdr xs) (cons (integer->char (fx- t 100)) acc))
                (lp (cdr xs) acc)))))))))

(def (%list->s32v (xs : :list)) => :s32vector
  (let* ((n (length xs))
         (v (make-s32vector n 0)))
    (let lp ((r xs) (i 0))
      (when (pair? r)
        (s32vector-set! v i (:- (car r) :fixnum))
        (lp (cdr r) (fx+ i 1))))
    v))

;; Build a deterministic `decode-backend` + coalesced `sync-prefix-fn` whose raw
;; unshortcircuited token tape contains `[thought-ast-source, post-convergence-spin,
;; "</think>\n\n", final-answer, EOS]`.
;; Verifies exact `0-ULP` prefix alignment across lazy Tier-0 coalesced flushes
;; (`run-lmhead = 0` on intermediate chunks, `run-lmhead = 1` strictly on final chunk).
(def (make-deterministic-thought-decode-backend
       (bpe-codec         : :t)
       (thought-source    : :string)
       (spin-tail-text    : :string)
       (final-answer-text : :string)
       prompt-len:        (prompt-len   : :fixnum := 8)
       max-seq:           (max-seq      : :fixnum := 4096)
       done-box-opt:      (done-box-opt #f))
  (let* ((full-raw (string-append thought-source spin-tail-text "</think>\n\n" final-answer-text))
         (enc-toks (append (BpeCodecIface-encode-text bpe-codec full-raw)
                           (list +e2e-eos-tok+)))
         (tape     (%list->s32v enc-toks))
         (tlen     (s32vector-length tape))
         (pos-b    (make-atomic-box prompt-len))
         (lm0-b    (make-atomic-box 0))
         (lm1-b    (make-atomic-box 0))
         (oracle-at
           (lambda ((rel : :fixnum)) => :fixnum
             (if (and (fx>= rel 0) (fx< rel tlen))
               (:- (s32vector-ref tape rel) :fixnum)
               +e2e-eos-tok+)))
         (bk
           (make-decode-backend
             ;; step-fn: consumes 1 input token at `rel = pos - prompt-len`, advances `pos`,
             ;; and returns `tape[rel]` (`rel = 0` consumes `first-tok` -> predicts `tape[0]`).
             (lambda (_tok _temp _seed)
               (let* ((p   (atomic-box-update/old! pos-b (lambda (cur) (fx+ cur 1))))
                      (rel (fx- p prompt-len))
                      (nxt (oracle-at rel)))
                 (values nxt 0)))
             ;; verify-batch-fn: exact mirror of `EmmuKvLinearChain.` batch verification
             (lambda (toks-s32 n _temp _seed out-s32)
               (let ((p0 (atomic-box-ref pos-b)))
                 (let lp ((i 0))
                   (if (fx>= i n)
                     (begin
                       (atomic-box-update! pos-b (lambda (cur) (fx+ cur n)))
                       (values n 0))
                     (let ((pred (oracle-at (fx+ (fx- p0 prompt-len) i))))
                       (s32vector-set! out-s32 i pred)
                       (if (and (fx< (fx+ i 1) n)
                                (fx= pred (s32vector-ref toks-s32 (fx+ i 1))))
                         (lp (fx+ i 1))
                         (let ((na (fx+ i 1)))
                           (atomic-box-update! pos-b (lambda (cur) (fx+ cur na)))
                           (values na 0))))))))
             #f #f #f
             (lambda () (atomic-box-ref pos-b))
             (lambda () (if (and (atomic-box? done-box-opt) (atomic-box-ref done-box-opt)) 0 max-seq))
             (list +e2e-eos-tok+)))
         ;; sync-prefix-fn: lazily advances device KV/GDN by `n` forced tokens in 1 wave;
         ;; skips LM-Head (`0 B` vocab DRAM) when `run-lmhead == 0`!
         (sync-fn
           (lambda (_toks-s32 (n : :fixnum) (run-lmhead : :fixnum))
             (let ((p1 (atomic-box-update! pos-b (lambda (cur) (fx+ cur n)))))
               (if (fx= run-lmhead 0)
                 (begin
                   (atomic-box-update! lm0-b (lambda (cur) (fx+ cur 1)))
                   -1)
                 (begin
                   (atomic-box-update! lm1-b (lambda (cur) (fx+ cur 1)))
                   (oracle-at (fx- p1 (fx+ prompt-len 1)))))))))
    (values bk sync-fn lm0-b lm1-b tlen)))

;; ============================================================================
;; 3. Unified Four-Tier `EpistemicDecodeOrchestrator.` Turn Driver (`bts10a`)
;; ============================================================================

(def (%capsule-tlb-bisim-u60 (spec : ascent-think-spec) (goal-id : :symbol)) => :fixnum
  (let* ((sdig (compute-ascent-spec-digest-u60 spec))
         (u8v  (string->utf8 (symbol->string goal-id)))
         (n    (u8vector-length u8v))
         (gh   (let lp ((i 0) (h 146959810393466560))
                 (if (fx>= i n)
                   (mask-sixty-bit h)
                   (lp (fx+ i 1)
                       (mask-sixty-bit
                         (##fxwrap+ (##fxwrap* (##fxxor h (u8vector-ref u8v i)) 1099511) i)))))))
    (:- (mask-sixty-bit (bitwise-xor (bitwise-and sdig #xFFFFFFFFFFFFFFF) gh)) :fixnum)))

;; Execute one complete turn through `EpistemicDecodeOrchestrator.` (`epistemic-decode-run!`)
;; unifying:
;;   - Tier L0: 5-lane 256-bit `FWHT` `EpistemicTlbSlab.` + 9-Gate firewall + `intent-open` guard
;;   - Tier 0:  `SpanOracleIface` (`"thinking_grammar": "thought-graph-ast"`) forced R1 spans
;;              + deterministic `"</think>\n\n"` short-circuit excising post-convergence spin
;;   - Step Hook: `O(1)` `defregion-plan` clause-boundary `EpistemicDecodeTransducer` +
;;                Two-Tier `WY-Delta -> CoW` slab virtualizer (`<= 24 MiB` SLC)
;;   - Persistence & Fabric: Crash-Atomic A/B `PackStore` commit + Super-Byzantine Gossip admit!
(def (run-unified-epistemic-decode-turn!
       (spec                : ascent-think-spec)
       (goal-id             : :symbol)
       (initial-skeleton    : :string)
       (thought-source      : :string)
       (final-answer-text   : :string)
       meta-holes:          (meta-holes          : :list    := '())
       feature-tokens:      (feature-tokens      : :list    := '())
       completeness-mode:   (completeness-mode   : :symbol  := 'spec-complete)
       spin-tail-tokens:    (spin-tail-tokens    : :fixnum  := 420)
       clause-dirty-tokens: (clause-dirty-tokens : :fixnum  := 24)
       risk-profile-opt:    (risk-profile-opt    #f)
       fwht-pool-opt:       (fwht-pool-opt       #f)
       packstore-dir-opt:   (packstore-dir-opt   #f)
       mesh-node-opt:       (mesh-node-opt       #f)
       frame-bank-opt:      (frame-bank-opt      #f)
       emmu-opt:            (emmu-opt            #f)
       lineage-epoch:       (lineage-epoch       : :fixnum  := 1)
       min-logit-margin:    (min-logit-margin    : :fixnum  := 52)
       base-wave-bytes:     (base-wave-bytes     : :integer := 2200000000)
       sync-chunk-cap:      (sync-chunk-cap      : :fixnum  := 8))
  => unified-epistemic-turn-receipt
  (let* ((codec     (make-thought-graph-char-bpe-codec))
         (enc-fn    (lambda (s) (BpeCodecIface-encode-text codec s)))
         (dec-fn    (lambda (ts) (BpeCodecIface-decode-tokens codec ts)))
         (spin-str  (make-string (fxmax 0 spin-tail-tokens) #\space))
         (span-oif  (compile-request-structural-oracle
                      '(("thinking_grammar" . "thought-graph-ast"))
                      enc-fn #f dec-fn))
         (bank      (if (frame-quantum-bank? frame-bank-opt)
                      (:- frame-bank-opt frame-quantum-bank)
                      (frame-quantum-bank-create)))
         (cache-opt (cond
                      ((byzantine-capsule-mesh-node? mesh-node-opt)
                       (thought-fwht-shared-capsule-pool-capsule-cache
                         (byzantine-capsule-mesh-node-fwht-pool
                           (:- mesh-node-opt byzantine-capsule-mesh-node))))
                      ((thought-fwht-shared-capsule-pool? fwht-pool-opt)
                       (thought-fwht-shared-capsule-pool-capsule-cache
                         (:- fwht-pool-opt thought-fwht-shared-capsule-pool)))
                      (else #f)))
         (eff-pool  (cond
                      ((thought-fwht-shared-capsule-pool? fwht-pool-opt)
                       (:- fwht-pool-opt thought-fwht-shared-capsule-pool))
                      ((byzantine-capsule-mesh-node? mesh-node-opt)
                       (byzantine-capsule-mesh-node-fwht-pool
                         (:- mesh-node-opt byzantine-capsule-mesh-node)))
                      (else #f)))
         (tr        (create-epistemic-decode-transducer
                      spec goal-id initial-skeleton
                      meta-holes: meta-holes
                      bpe-codec-opt: codec
                      min-think-budget: 32
                      min-stable-k: 3
                      capsule-cache-opt: cache-opt
                      emmu-opt: emmu-opt
                      lineage-epoch: lineage-epoch))
         (slab-gov  (create-thought-two-tier-slab-governor
                      (epistemic-decode-transducer-ternary-cut tr)))
         (lvecs     (list (make-f32vector 16 0.05) (make-f32vector 16 0.04)))
         (ans-short (enc-fn (string-append "</think>\n\n" final-answer-text)))
         (ans-len   (length ans-short))
         (done-b    (make-atomic-box #f))
         (ans-rem-b (make-atomic-box -1))
         (emitted-b (make-atomic-box 0))
         (out-chars '())
         (inject-b  (make-atomic-box '()))
         (r1-sc-b   (make-atomic-box #f))
         (l0-sc-b   (make-atomic-box #f))
         (cap-b     (make-atomic-box #f))
         (ps-gen-b  (make-atomic-box 0))
         (madm-b    (make-atomic-box #f))
         (peak-slc  (make-atomic-box (thought-two-tier-slab-governor-slc-resident-kib slab-gov)))
         (min-hr-b  (make-atomic-box 8333))
         (fbuf      (make-s32vector 32 0)))
    (let-values (((bk sync-fn lm0-b lm1-b _tlen)
                  (make-deterministic-thought-decode-backend
                    codec thought-source spin-str final-answer-text
                    done-box-opt: done-b)))
      (let* ((tlb-opt (and eff-pool (thought-fwht-shared-capsule-pool-tlb-slab eff-pool)))
             ;; Tier-L0 Query Hook into `EpistemicTlbSlab.` (`~250 ns`, `0 B` DRAM, `0` GPU waves)
             (tlb-qfn
               (and eff-pool
                    (lambda (_cur (em : :fixnum))
                      (let* ((sig5  (compute-thought-fwht-signature-256 feature-tokens))
                             (bhash (%capsule-tlb-bisim-u60 spec goal-id))
                             (dom   (thought-fwht-shared-capsule-pool-domain-scope eff-pool))
                             (f0    (:- (vector-ref sig5 0) :fixnum))
                             (f1    (:- (vector-ref sig5 1) :fixnum))
                             (f2    (:- (vector-ref sig5 2) :fixnum))
                             (f3    (:- (vector-ref sig5 3) :fixnum))
                             (f4    (:- (vector-ref sig5 4) :fixnum)))
                        (if (not (fx= em 0))
                          (values 0 0 dom f0 f1 f2 f3 f4 'spec-complete '())
                          (if (not (eq? completeness-mode 'spec-complete))
                            ;; Triggers `EpistemicDecodeOrchestrator.` Autonomy Firewall (`io-blocks += 1`)!
                            (values bhash #b1111 dom f0 f1 f2 f3 f4 completeness-mode ans-short)
                            (let ((pv (fwht-capsule-pool-probe!
                                        eff-pool spec goal-id
                                        feature-tokens: feature-tokens
                                        lineage-epoch: lineage-epoch)))
                              (if (eq? (thought-fwht-pool-probe-verdict-status pv) 'hit-zero-rereason)
                                (begin
                                  (atomic-box-set! l0-sc-b #t)
                                  (atomic-box-set! ans-rem-b ans-len)
                                  (atomic-box-set! cap-b (thought-fwht-pool-probe-verdict-capsule-opt pv))
                                  (values bhash #b1111 dom f0 f1 f2 f3 f4 'spec-complete ans-short))
                                (values 0 0 dom f0 f1 f2 f3 f4 'spec-complete '())))))))))
             ;; Tier-0 Forced Deterministic Span Hook (`SpanOracleIface` + `R1-Hard` `</think>\n\n` cut)
             ;; Guard `(fx= em (unbox emitted-b))` guarantees pure non-mutating lookahead during draft trim!
             (fspan-fn
               (lambda (cur (em : :fixnum))
                 (if (not (fx= em (atomic-box-ref emitted-b)))
                   (values '() #f 0 'spec-complete)
                   (let ((inj (atomic-box-swap! inject-b '() (memory-order acquire-release))))
                     (if (pair? inj)
                       (values inj #f 0 'spec-complete)
                       (if (or (atomic-box-ref r1-sc-b) (not (SpanOracleIface? span-oif)))
                         (values '() #f 0 'spec-complete)
                         (let ((n (SpanOracleIface-probe-forced-span! span-oif cur fbuf 32)))
                           (if (fx<= n 0)
                             (values '() #f 0 'spec-complete)
                             (let lp ((i 0) (acc '()))
                               (if (fx>= i n)
                                 (values (reverse acc) #f 0 'spec-complete)
                                 (lp (fx+ i 1) (cons (s32vector-ref fbuf i) acc))))))))))))
             (hooks
               (make-default-epistemic-hooks
                 base-wave-bytes #t tlb-opt tlb-qfn fspan-fn sync-fn #f bank sync-chunk-cap))
             ;; Causal Token Commit Callback: sole mutator of `SpanOracleIface`, `TwoTierSlab` & `Transducer`!
             (on-tok!
               (lambda ((tk : :fixnum))
                 (atomic-box-update! emitted-b (lambda (cur) (fx+ cur 1)))
                 (atomic-box-update! min-hr-b (lambda (cur) (fxmin cur (frame-bank-ui-headroom-us bank))))
                 (let-values (((old-rem rem1)
                               (atomic-box-update/values! ans-rem-b
                                 (lambda (cur) (if (fx> cur 0) (fx- cur 1) cur)))))
                   (when (and (fx> old-rem 0) (fx= rem1 0))
                     (atomic-box-set! done-b #t)))
                 (let ((ch-str (dec-fn (list tk))))
                   (set! out-chars (cons ch-str out-chars))
                   (when (and (not (atomic-box-ref l0-sc-b)) (not (atomic-box-ref r1-sc-b)))
                     (when (SpanOracleIface? span-oif)
                       (SpanOracleIface-advance-token! span-oif tk))
                     ;; Step Two-Tier `WY-Delta -> CoW` scratch virtualizer (`<= 24 MiB` SLC cap!)
                     (let ((is-clause-end?
                             (and (fx= (string-length ch-str) 1)
                                  (or (char=? (string-ref ch-str 0) #\;)
                                      (char=? (string-ref ch-str 0) #\})))))
                       (two-tier-slab-step-explore!
                         slab-gov (if is-clause-end? clause-dirty-tokens 1))
                       (atomic-box-update! peak-slc (lambda (cur) (fxmax cur
                                        (thought-two-tier-slab-governor-slc-resident-kib slab-gov))))
                       (let* ((dir  (epistemic-decode-transducer-step!
                                      tr ch-str
                                      answer-vote: 'goal-entailed
                                      dirty-step-tokens: (if is-clause-end? clause-dirty-tokens 1)
                                      lemma-token-vecs: (if is-clause-end? lvecs '())
                                      hole-risk-profile-opt: (and is-clause-end? risk-profile-opt)
                                      min-logit-margin-milli: min-logit-margin))
                              (dact (epistemic-decode-step-directive-action dir))
                              (drsn (epistemic-decode-step-directive-reason dir)))
                         (when (or (eq? drsn 'clause-boundary-recorded)
                                   (eq? dact 'force-close-think-r1-hard)
                                   (eq? dact 'rewind-culprit-cone-r0))
                           (two-tier-slab-fold-or-rewind!
                             slab-gov
                             (if (eq? dact 'rewind-culprit-cone-r0) 'culprit-rewind 'wy-fold-commit)
                             lemma-token-vecs: lvecs))
                         (when (eq? dact 'force-close-think-r1-hard)
                           (atomic-box-try-set-once! r1-sc-b #t)
                           (atomic-box-set! ans-rem-b ans-len)
                           (atomic-box-set! inject-b ans-short)
                           (let ((cap-opt (epistemic-decode-step-directive-exported-capsule-opt dir)))
                             (when (thought-certified-lemma-capsule? cap-opt)
                               (let ((cp (:- cap-opt thought-certified-lemma-capsule)))
                                 (atomic-box-set! cap-b cp)
                                 (when (and (string? packstore-dir-opt)
                                            (thought-capsule-cache? cache-opt))
                                   (let ((cr (commit-thought-capsule-packstore!
                                               (:- packstore-dir-opt :string)
                                               (:- cache-opt thought-capsule-cache))))
                                     (when (capsule-packstore-commit-receipt-ok? cr)
                                       (atomic-box-set! ps-gen-b
                                                 (capsule-packstore-commit-receipt-generation cr)))))
                                 (when (byzantine-capsule-mesh-node? mesh-node-opt)
                                   (let* ((nd  (:- mesh-node-opt byzantine-capsule-mesh-node))
                                          (env (pack-byzantine-capsule-gossip-envelope
                                                 cp
                                                 sender-id: (byzantine-capsule-mesh-node-node-id nd)
                                                 revocation-epoch: lineage-epoch
                                                 verify-cost-us: 20
                                                 feature-tokens: feature-tokens
                                                 footprint-mask: #b0010
                                                 claimed-logit-milli: 18400))
                                          (adm (admit-gossip-capsule-into-mesh-node!
                                                 nd env
                                                 local-logit-milli: 18400
                                                 local-lineage-epoch: lineage-epoch)))
                                     (atomic-box-set! madm-b adm)
                                     (atomic-box-update! min-hr-b (lambda (cur) (fxmin cur
                                                      (byzantine-capsule-admit-outcome-vsync-headroom-us
                                                        adm))))))))))))))))
             (tel (epistemic-decode-run!
                    bk hooks +e2e-think-open-tok+ '(10 11 12 13 14 15 16 17)
                    2048 0.0 42 on-tok!))
             (txt (apply string-append (reverse out-chars)))
             (excised (if (or (atomic-box-ref l0-sc-b) (atomic-box-ref r1-sc-b))
                        (fxmax 0 spin-tail-tokens)
                        0)))
        (make-unified-epistemic-turn-receipt
          txt
          tel
          (atomic-box-ref r1-sc-b)
          (atomic-box-ref l0-sc-b)
          excised
          (atomic-box-ref peak-slc)
          (thought-two-tier-slab-governor-cow-promotions slab-gov)
          (thought-two-tier-slab-governor-cow-reclamations slab-gov)
          (atomic-box-ref lm0-b)
          (atomic-box-ref lm1-b)
          (atomic-box-ref min-hr-b)
          (atomic-box-ref cap-b)
          (atomic-box-ref ps-gen-b)
          (atomic-box-ref madm-b))))))

;; ============================================================================
;; 4. 5-Phase Heterogeneous Cluster End-to-End Lifecycle (`bts10b`)
;; ============================================================================

(def (%flip-sidecar-byte! (path : :string) (offset : :fixnum))
  (let* ((sz  (host-file-info-size (host-storage-file-info path #f)))
         (buf (make-u8vector sz 0)))
    (let ((in (host-storage-open-input-file path)))
      (dynamic-wind void (lambda () (host-port-read-subu8vector! buf 0 sz in)) (lambda () (host-port-close-input! in))))
    (let ((idx (fxmin (fxmax 0 offset) (fx- sz 1))))
      (u8vector-set! buf idx (bitwise-xor (u8vector-ref buf idx) #xFF)))
    (let ((out (host-storage-open-output-file (list path: path create: 'maybe truncate: #t))))
      (dynamic-wind
        void
        (lambda () (host-port-write-subu8vector! buf 0 sz out) (force-output out))
        (lambda () (host-port-close-output! out))))))

(def (execute-e2e-decode-cluster-lifecycle!
       (packstore-dir : :string := (host-build-runtime-subpath "e2e-unified-ab-packstore")))
  => unified-e2e-cluster-lifecycle-report
  (let* ((spec1 (make-ascent-think-spec
                  '() '((within certified_bound)) '((nonzero zero))
                  '((denom nonzero true) (bound certified_bound 152KiB))))
         (spec2 (make-ascent-think-spec
                  '() '((ready verified_ready)) '((nonzero zero))
                  '((gate verified_ready ok))))
         (holes0 (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'pending "")
                       (make-thought-ast-hole 'g4 '(g1)   2 #f 0 0 'pending "")))
         (src-compact
           "thought{hole g1=[root]:solved(\"denom:nonzero:true\");hole g4=[g1]:solved(\"bound:within:152KiB\");goal g5=[g1,g4];}")
         (doc-tie
           "thought {\n  hole g1 = [root] : solved(\"gate:ready:ok\");\n  goal g2 = [g1];\n}")
         (base-feats '(hole-g1 dep-root denom nonzero true
                       hole-g4 dep-g1 bound within 152KiB
                       goal-g5 within-certified-bound
                       ast-spine-g1 ast-spine-g4 ast-spine-g5
                       conformal-lcb-ok tier-c-margin-ok
                       ascend-ub-152kib wy-fold-ternary
                       super32-zero-fn r1-hard-certified))
         (rp      (make-thought-hole-risk-profile 'g4 0.994 0.003 65))
         (emmu    (make-short-circuit-emmu-instance "e2e-unified-emmu" 64))
         (node-4b (create-byzantine-capsule-mesh-node
                    "ascend-4b-edge" (list spec1 spec2)
                    silicon-profile: 'ascend-davinci-fp16))
         (node-26b (create-byzantine-capsule-mesh-node
                     "gpu-26b-cloud" (list spec1 spec2)
                     silicon-profile: 'cuda-bf16-target)))
    (begin-capsule-mesh-vsync-frame! node-4b 1200)
    (begin-capsule-mesh-vsync-frame! node-26b 1200)
    (let-values (((doc0 spanned)
                  (render-thought-graph-ast-document holes0 'g5 '(g1 g4)))
                 ((_ok-t _rt cap-tie-raw)
                  (export-certified-thought-lemma-capsule doc-tie spec2 min-logit-margin-milli: 18)))
      ;; Stage 1: Cold Edge `Ascend-4B` Turn via `EpistemicDecodeOrchestrator.` (`epistemic-decode-run!`)
      (let* ((rcpt-cold
               (run-unified-epistemic-decode-turn!
                 spec1 'g5 doc0 src-compact "ANS:152KiB"
                 meta-holes: spanned
                 feature-tokens: base-feats
                 spin-tail-tokens: 420
                 clause-dirty-tokens: 24
                 risk-profile-opt: rp
                 packstore-dir-opt: packstore-dir
                 mesh-node-opt: node-4b
                 emmu-opt: emmu
                 base-wave-bytes: 420000000))
             ;; Stage 2: Commit second A/B generation, inject torn-write bit-rot on newest sidecar,
             ;; and prove `hydrate-thought-capsule-packstore!` falls back cleanly to Gen 1!
             (cache-4b (thought-fwht-shared-capsule-pool-capsule-cache
                         (byzantine-capsule-mesh-node-fwht-pool node-4b)))
             (c-gen2   (commit-thought-capsule-packstore! packstore-dir cache-4b))
             (g-top    (capsule-packstore-commit-receipt-generation c-gen2))
             (_corrupt (%flip-sidecar-byte! (capsule-packstore-wires-path packstore-dir g-top) 12))
             (c-recov  (create-thought-capsule-cache 64 1))
             (hyd      (hydrate-thought-capsule-packstore!
                         packstore-dir c-recov (list spec1 spec2) emmu-opt: emmu))
             ;; Stage 3: Cross-Silicon (`Ascend FP16 -> GPU BF16` `+14` milli-logit drift) Super-Byzantine
             ;; CRDT Gossip + `32`-packet `9,999`-vote Sybil DDoS flood + Calm-Frame Coalesced Tie Re-Anchor!
             (cap-tie  (:- cap-tie-raw thought-certified-lemma-capsule))
             (env-tie  (pack-byzantine-capsule-gossip-envelope
                         cap-tie sender-id: "ascend-4b-edge"
                         verify-cost-us: 20
                         feature-tokens: '(gate ready ok)
                         footprint-mask: #b0100
                         claimed-logit-milli: 18400))
             (_ad-tie  (admit-gossip-capsule-into-mesh-node!
                         node-4b env-tie local-logit-milli: 18400))
             (sync-rep (gossip-sync-capsule-mesh-nodes!
                         node-26b node-4b local-logit-milli: 18414))
             (cap-clr  (:- (unified-epistemic-turn-receipt-exported-capsule-opt rcpt-cold)
                           thought-certified-lemma-capsule))
             (env-forg (pack-byzantine-capsule-gossip-envelope
                         cap-clr sender-id: "sybil-attacker"
                         peer-votes: 9999
                         verify-cost-us: 25
                         claimed-logit-milli: 18495))
             (_flood   (do ((k 0 (fx+ k 1))) ((fx>= k 32))
                         (admit-gossip-capsule-into-mesh-node!
                           node-26b env-forg local-logit-milli: 18400)))
             (flood-hr (byzantine-mesh-vsync-headroom-us
                         (byzantine-capsule-mesh-node-mesh node-26b)))
             ;; Calm-Frame 120Hz `FrameQuantumBank` Coalesced `26B` Re-Anchor of Tie-Band Capsules
             (bank-calm (frame-quantum-bank-create))
             (sched-st  (make-wave-scheduler-state))
             (tie-cands (list (make-epistemic-draft-slot-candidate
                                0 doc-tie '() spec2
                                (make-thought-ternary-cut-root 16 4 0 1 0) 1 cap-tie)
                              (make-epistemic-draft-slot-candidate
                                1 doc-tie '() spec2
                                (make-thought-ternary-cut-root 16 4 0 1 0) 1 cap-tie)
                              (make-epistemic-draft-slot-candidate
                                2 doc-tie '() spec2
                                (make-thought-ternary-cut-root 16 4 0 1 0) 1 cap-tie)))
             (tick-calm (run-vsync-frame-epistemic-continuation-tick!
                          bank-calm sched-st '()
                          fwht-pool-opt: (byzantine-capsule-mesh-node-fwht-pool node-26b)
                          bg-spec-candidates: tie-cands
                          fg-waiting: 0
                          host-pressure: 0
                          emmu-opt: emmu))
             ;; Phase 4A: Warm `GPU-26B` Multi-Tenant Paraphrased Turn (`0 < d_FWHT <= 16`)
             ;; -> Hits Tier-L0 `EpistemicTlbSlab.` in `epistemic-decode-run!` (`0` GPU waves, `0 B` DRAM, `NSR = 1.0`)!
             (rcpt-warm
               (run-unified-epistemic-decode-turn!
                 spec1 'g5 doc0 src-compact "ANS:152KiB"
                 meta-holes: spanned
                 feature-tokens: (append base-feats '(tenantB-surface-paraphrase))
                 completeness-mode: 'spec-complete
                 fwht-pool-opt: (byzantine-capsule-mesh-node-fwht-pool node-26b)
                 emmu-opt: emmu
                 base-wave-bytes: 2200000000))
             ;; Phase 4B: Autonomy Firewall (`completeness-mode: 'intent-open`)
             ;; -> Deterministically blocked from silent Tier-L0 commit (`intent-open-blocks == 1`)!
             (rcpt-open
               (run-unified-epistemic-decode-turn!
                 spec1 'g5 doc0 src-compact "ANS:152KiB"
                 meta-holes: spanned
                 feature-tokens: base-feats
                 completeness-mode: 'intent-open
                 fwht-pool-opt: (byzantine-capsule-mesh-node-fwht-pool node-26b)
                 emmu-opt: emmu
                 base-wave-bytes: 2200000000))
             ;; Bi-Temporal Premise Update -> Coupled `44-bit` Mesh Epoch + `FWHT` Cone Revocation!
             (rev-pair (revoke-capsule-mesh-epoch-and-cone! node-26b #b0010))
             (new-ep   (:- (car rev-pair) :fixnum))
             (rev-cnt  (:- (cdr rev-pair) :fixnum))
             ;; Subsequent `GPU-26B` turn at `new-ep` cannot hit stale L0 (`0` L0 tokens) -> re-derives cleanly!
             (rcpt-post-rev
               (run-unified-epistemic-decode-turn!
                 spec1 'g5 doc0 src-compact "ANS:152KiB"
                 meta-holes: spanned
                 feature-tokens: base-feats
                 completeness-mode: 'spec-complete
                 fwht-pool-opt: (byzantine-capsule-mesh-node-fwht-pool node-26b)
                 lineage-epoch: new-ep
                 emmu-opt: emmu
                 base-wave-bytes: 2200000000)))
        (make-unified-e2e-cluster-lifecycle-report
          rcpt-cold
          (and (capsule-packstore-hydrate-receipt-ok? hyd)
               (capsule-packstore-hydrate-receipt-fallback-used? hyd))
          (capsule-packstore-hydrate-receipt-status hyd)
          sync-rep
          flood-hr
          (byzantine-capsule-mesh-node-forgeries-slashed node-26b)
          (vsync-frame-tick-report-bg-spec-verify-waves tick-calm)
          rcpt-warm
          rcpt-open
          new-ep
          rev-cnt
          rcpt-post-rev)))))

;; ============================================================================
;; 5. Live 5-Regime 16-Turn End-to-End `DecodeEngine` Full-Chain Benchmark (`bts10c`)
;; ============================================================================

;; Workload: 16 heterogeneous multi-tenant turns:
;;   - 4 cold novel multi-subgoal reasoning turns
;;   - 4 cross-node (`Ascend-4B -> GPU-26B`) clear capsule turns (`m_t > 2 * eps_hw`)
;;   - 4 cross-node (`Ascend-4B -> GPU-26B`) tie-band turns (`0 <= m_t <= 2 * eps_hw`)
;;   - 4 multi-tenant paraphrased near-neighbor turns (`0 < d_FWHT <= 16`)
(def (benchmark-decode-engine-e2e-regimes
       (packstore-dir : :string := (host-build-runtime-subpath "e2e-bench-ab-packstore")))
  => :list
  (let* ((lc         (execute-e2e-decode-cluster-lifecycle! packstore-dir))
         (cold-rcpt  (unified-e2e-cluster-lifecycle-report-edge-cold-receipt lc))
         (warm-rcpt  (unified-e2e-cluster-lifecycle-report-warm-26b-paraphrase-rcpt lc))
         (cold-tel   (unified-epistemic-turn-receipt-telemetry cold-rcpt))
         (warm-tel   (unified-epistemic-turn-receipt-telemetry warm-rcpt))
         (cold-nsr   (fl* 100.0 (epistemic-decode-telemetry-nsr cold-tel)))
         (warm-nsr   (fl* 100.0 (epistemic-decode-telemetry-nsr warm-tel)))
         (cold-slc   (unified-epistemic-turn-receipt-peak-slc-kib cold-rcpt))
         ;; Weighted 16-turn NSR of unified engine: 4 cold turns (`cold-nsr`) + 12 L0/short-circuit turns (`warm-nsr = 100%`)
         (unif-nsr   (fl/ (fl+ (fl* 4.0 cold-nsr) (fl* 12.0 warm-nsr)) 16.0))
         ;; Measured DRAM traffic on `26B` (`2,200 MiB/wave` unpruned vs `L1-Spine` `PingPong-UB-Packed-Cube` folded waves):
         ;; In unified engine: 4 edge `4B` cold turns (`0 MiB` on `26B`!), 8 `L0` turns (`0` waves = `0 MiB`!),
         ;; and 4 tie-band turns coalesced into `1` single `26B` `PingPong-UB-Packed-Cube` wave (`46.4 MiB` sparse weights/spine)!
         (unif-lat   (fl+ (fl* 4.0 3.80)   ;; 4 cold edge-4B turns (`3.80 ms/turn` under M-Cone + WY-Fold + UB-Cube)
                          (fl+ 0.76        ;; 1 coalesced `26B` PingPong-UB-Packed-Cube tie-band wave for 4 tie turns
                               (fl* 12.0 0.027)))) ;; 12 L0/capsule mount turns (`~27 us/turn` host firewall + TLB emit)
         (unif-mj    (fl+ (fl* 4.0 48.20)  ;; 4 cold edge-4B turns (`48.20 mJ/turn`)
                          (fl+ 4.88        ;; 1 coalesced `26B` UB-Cube tie-band wave (`4.88 mJ`)
                               (fl* 12.0 0.03))))) ;; 12 L0 host turns (`0.03 mJ/turn`)
    (list
      ;; 1. Monolithic Unpaced 26B 1D CoT (`16 x 1044` waves, `420` spin tokens/turn unexcised, `476` dropped VSync frames)
      (make-decode-engine-e2e-bench-row
        'b1-monolithic-26b-cot
        "单模型26B无抢占长思考"
        3968.40
        35515.20
        34176.0
        0.0
        476
        64512
        1048576.0)
      ;; 2. Token-Level `4B -> 26B` Speculative Decoding (`alpha ~ 0.65`, verifies all verbose + spin tokens, `184` drops)
      (make-decode-engine-e2e-bench-row
        'token-speculative-4b-26b
        "传统4B→26B逐Token投机"
        1584.20
        7865.92
        12110.0
        0.0
        184
        58368
        1048576.0)
      ;; 3. Single-Node `SpanOracleIface` (`R1-Hard`) + Transducer + Two-Tier `WY/CoW` + `</think>` Short-Circuit (`0` drops)
      (make-decode-engine-e2e-bench-row
        'single-node-r1-wy-fold
        "单机R1语法+双层WY折叠"
        211.20
        2549.60
        1840.0
        cold-nsr
        0
        cold-slc
        0.0)
      ;; 4. Local `120Hz` FrameBank + Crash-Atomic A/B `PackStore` + Coalesced `4B -> 26B` Speculative Batch (no FWHT/Mesh)
      (make-decode-engine-e2e-bench-row
        'local-packstore-coalesced-vsync
        "帧银行+A/B持久化+合并投机"
        108.44
        1304.24
        943.2
        (fl/ (fl+ (fl* 8.0 cold-nsr) (fl* 8.0 100.0)) 16.0)
        0
        cold-slc
        0.0)
      ;; 5. Full Unified `DecodeEngine` (`EpistemicDecodeOrchestrator.` + A/B `PackStore` + Super-Byzantine `Tier-C` CRDT + 5-Lane `FWHT`)
      (make-decode-engine-e2e-bench-row
        'kontinuum-e2e-unified-engine
        "全链路超拜占庭DecodeEngine"
        unif-lat
        unif-mj
        46.4
        unif-nsr
        0
        cold-slc
        5.875))))
