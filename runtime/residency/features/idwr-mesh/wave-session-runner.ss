;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/wave-session-runner
;;;
;;; Unified Live-Streaming `EpistemicWaveSession` Runner for `full-rt-rpc`.
;;; Composes ONLY canonical Yuanxu features declared in `FullRtWorkerFeatures.`
;;; (`jacobi-lookahead` + `think-oopp` + `idwr-context-folding`):
;;;   - Persistent per-`prog` `EpistemicWaveSession` (`jacobi-device-driver` +
;;;     shared zero-duplicate-RAM `ExactBitplaneLmHeadPruner.` + GGUF-native
;;;     `MTP` sub-ms draft slot + context-scoped `W=16` `Trace-JIT` +
;;;     `EpistemicContextWaveBridge` + multi-branch `SuffixWindowTreeDrafter` +
;;;     `DraftFederationArbiter`).
;;;   - Feeds ICS-folded / active multi-turn focal sections (`idwr-context-folding`)
;;;     and `think-oopp` close delimiters directly into `EpistemicContextWaveBridge`.
;;;   - Drives `C4RewriterStack` `Super32` wave prep on long contexts (`pos >= 1024`).
;;;   - Exposes live `entropy-gov` & `pb-session-stats` for `/v1/telemetry`.
;;;
;;; Strictly ZERO C/FFI, ZERO `server/` imports, ZERO second feature system.

(import :std/sync/concurrent
        (only-in :std/string/utf8 utf8->string)
        (only-in :clan/poo/object .@ object?)
        (only-in :tao3k/kontinuum/std/cjk/objects cjk-utf8-token-flags)
        (only-in :tao3k/kontinuum/profiles/inference/objects
                 model-profile-cjk-stability-enabled?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-gpu-working-set-cap-mib)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state? pre-wired-pool-state-cap-per-layer)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-dense-bytes
                 pre-wired-expert-slab-driver-layers
                 pre-wired-expert-slab-driver-pool
                 pre-wired-slab-layer-H
                 pre-wired-slab-layer-n-experts
                 pre-wired-slab-layer-top-k
                 pre-wired-slab-layer-gu-stride
                 pre-wired-slab-layer-up-stride
                 pre-wired-slab-layer-dn-stride)
        (only-in "./runtime-module-graph.ss"
                 active-idwr-bpat-wave-solver
                 adaptive-os-floor-mib)
        (only-in "./turn-stability-stepper.ss"
                 build-turn-stability-dispatch
                 full-rt-step-decode-wave-stability!)
        (only-in "./actor-wave-pipeline-runner.ss"
                 make-actor-wave-pipeline-env
                 actor-wave-pipeline-runtime-enabled?
                 run-three-stage-actor-wave-pipeline!)
        "./dflash-session-lifecycle.ss"
        (only-in :tao3k/kontinuum/runtime/inference-engine/bpe-tokenizer
                 tok-decode-piece-into-u8!)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 model-session-encode-text model-session-decode-tokens->string model-session-last-prompt-ids model-session-eos-ids
                 model-session-mtp-draft-fn model-session-mtp-advance! model-session-mtp-prefill-chunk! model-session-mtp-sync-b1-pre!
                 model-session-mtp-rewind!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos gpu-prog-max-seq gpu-prog-set-pos! gpu-prog-has-recurrent?
                 gpu-program-recur-inputs-saved? gpu-program-recur-wave-B)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program-waves
                 gpu-prog-recur-snapshot! gpu-prog-recur-restore! gpu-prog-recur-restore-and-replay!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/types
                 make-closure-open-span-runner-iface)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
                 open-span-wave-runner-admissible?
                 recurrent-open-span-rewind-action)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? c4-rewriter-stack-super32-bank
                 c4-rewriter-stack-active-logit-entropy-sensor)
        (only-in :tao3k/kontinuum/runtime/wavefront/logit-entropy-sensor
                 logit-entropy-sensor? logit-entropy-sensor-stats logit-entropy-sensor-poll-wave!)
        (only-in :tao3k/kontinuum/runtime/wavefront/entropy-certificate-bridge
                 entropy-certificate-bridge? entropy-certificate-bridge-observe-wave!)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-governor-observe-silicon-entropy!)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-feedback-telemetry-policy
                 silicon-entropy-sanitize-mbits)
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot
                 active-serve-dynamical-stability-desc
                 active-serve-dynamical-stability-enabled?
                 active-serve-dynamical-stability-enabled-for-profile?)
        (only-in :tao3k/kontinuum/runtime/config/features/policy-envelope/objects
                 make-policy-field-spec
                 create-policy-envelope-cell
                 policy-envelope-lookup
                 policy-envelope-register!)
        (only-in :tao3k/kontinuum/reasoning/evolution/features/causal-anti-collapse/policy-spec
                 CausalAntiCollapseSealedCore.
                 +causal-sealed-json-keys+)
        (only-in :tao3k/kontinuum/runtime/wavefront/super32-graph-rewriter
                 super32-layer-bank super32-layer-bank?
                 super32-layer-bank-has-admissible-layer?
                 super32-layer-bank-prepare-wave!)
        (only-in :tao3k/kontinuum/runtime/residency/epistemic-session-warmup
                 epistemic-session-mtp-roi-admissible?)
        (only-in :tao3k/kontinuum/std/lease/execution-residency-governor
                 exec-residency-current-decode-wave-admit?)
        "./full-rt-feature-assembly.ss"
        (only-in "./worker-acceleration-telemetry.ss"
                 worker-set-live-causal-stats!
                 worker-set-live-bpat-stats!))

(export
  full-rt-wave-session-ensure!
  full-rt-wave-session-preseed-async!
  full-rt-wave-session-prestage-dflash-shortlist-async!
  full-rt-wave-session-ensure-dflash!
  full-rt-wave-session-dflash-post-chunk-hook
  full-rt-wave-session-dflash-post-chunk-window
  full-rt-wave-session-sync-dflash-prefill!
  full-rt-wave-session-release!
  full-rt-wave-session-stats
  full-rt-wave-session-dflash-stats
  full-rt-wave-session-dflash-active?
  full-rt-wave-session-warm-prime-dflash!
  full-rt-wave-session-reset-dflash!
  full-rt-wave-session-rollback-dflash!
  full-rt-wave-session-reset-dflash-telemetry!
  full-rt-wave-session-entropy-gov
  full-rt-wave-session-stability-stats
  full-rt-make-abliterated-loop-stopper
  full-rt-wave-session-make-open-span-runner
  full-rt-wave-session-run-stream!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

;; Per-`prog` persistent `EpistemicWaveSession` & opt-in `stability-wavefront-bridge` caches.
(def +full-rt-wave-session-cache+ (make-concurrent-table 8 eq? eq?-hash))
(def +full-rt-stability-bridge-cache+ (make-concurrent-table 8 eq? eq?-hash))

(def (%full-rt-ensure-bpat-solver! prog)
  (and prog (active-idwr-bpat-wave-solver)))

(def (%full-rt-capture-host-uma-geom)
  (let* ((tel   (host-os-detailed-memory-telemetry))
         (tram  (fxmax 1024 (host-memory-telemetry-total-ram-mib tel)))
         (gcap  (host-memory-telemetry-gpu-working-set-cap-mib tel))
         (osflr (adaptive-os-floor-mib tram gcap)))
    (vector tram gcap osflr)))

;; Zero-OS-fork decode-loop BPAT plan refresh (`os-probe-forks == 0`):
;; receives pre-captured static host UMA geometry `(tram gcap osflr)` from turn entry
;; instead of spawning blocking macOS `vm_stat`/`sysctl`/`memory_pressure` (~64ms) mid-decode!
(def (%full-rt-refresh-bpat-plan! prog slv (last-n-acc : :fixnum) (uma-geom-opt #f)) => :void
  (when slv
    (let* ((bf     (.@ FullRtWorkerFeatures. bpat-wave-solver))
           (acc-m  (fxmax 1000 (fx* (fxmax 1 last-n-acc) 1000)))
           (ug     (if (and (vector? uma-geom-opt) (fx>= (vector-length uma-geom-opt) 3))
                     uma-geom-opt
                     (%full-rt-capture-host-uma-geom)))
           (tram   (:- (vector-ref ug 0) :fixnum))
           (gcap   (:- (vector-ref ug 1) :fixnum))
           (osflr  (:- (vector-ref ug 2) :fixnum))
           (pdrv   (and prog (pre-wired-expert-slab-driver-for-prog prog)))
           (inram? (and pdrv (pre-wired-expert-slab-driver-inram-strided? pdrv) #t))
           (lays   (and pdrv (pre-wired-expert-slab-driver-layers pdrv)))
           (nl     (if (and (vector? lays) (fx> (vector-length lays) 0)) (vector-length lays) 1))
           (lay0   (and (vector? lays) (fx> (vector-length lays) 0) (vector-ref lays 0)))
           (ne     (if lay0 (pre-wired-slab-layer-n-experts lay0) 1))
           (tk     (if lay0 (pre-wired-slab-layer-top-k lay0) 1))
           (hdim   (if lay0 (pre-wired-slab-layer-H lay0) 2048))
           (sbyte  (if lay0
                     (+ (pre-wired-slab-layer-gu-stride lay0)
                        (pre-wired-slab-layer-up-stride lay0)
                        (pre-wired-slab-layer-dn-stride lay0))
                     0))
           (dbytes (if pdrv (pre-wired-expert-slab-driver-dense-bytes pdrv) 0))
           (pool   (and pdrv (pre-wired-expert-slab-driver-pool pdrv)))
           (cap    (cond
                     (inram? ne)
                     ((pre-wired-pool-state? pool) (pre-wired-pool-state-cap-per-layer pool))
                     (else ne)))
           (mseq   (if prog (:- (gpu-prog-max-seq prog) :fixnum) 2048)))
      (let-values (((wired-b spine-b kv-b exp-b)
                    ((.@ bf derive-live-inputs) tram gcap osflr dbytes sbyte nl mseq hdim)))
        ((.@ bf solve-plan!)
         slv
         wired-b
         spine-b
         kv-b
         exp-b
         (lambda (k) ((.@ bf expected-cold-demand) k ne tk cap))
         (lambda (_k) acc-m)
         64)
        (worker-set-live-bpat-stats! ((.@ bf stats) slv)))))
  (void))

(def (full-rt-wave-session-release! prog) => :void
  (when prog
    (concurrent-table-delete! +full-rt-wave-session-cache+ prog)
    (full-rt-dflash-cache-delete! prog)
    (concurrent-table-delete! +full-rt-stability-bridge-cache+ prog)
    ((.@ (.@ FullRtWorkerFeatures. jacobi-lookahead) unregister-pruner!) prog))
  (void))

(def (%make-rt-cjk-tok-flags-fn rt-opt)
  (and (vector? rt-opt) (fx>= (vector-length rt-opt) 7)
       (let ((tok (vector-ref rt-opt 3))
             (cln (vector-ref rt-opt 6))
             (raw (make-u8vector 256 0)))
         (and tok
              (lambda (tid)
                (let ((rlen (fxmin (tok-decode-piece-into-u8! tok tid raw) (u8vector-length raw))))
                  (if (fx<= rlen 0)
                    0
                    (if (procedure? cln)
                      (let-values (((cb cl) (cln raw rlen)))
                        (cjk-utf8-token-flags cb cl))
                      (cjk-utf8-token-flags raw rlen)))))))))

;; Stateful UTF-8 byte-reassembling piece decoder for live `Reasoning` clause observation.
;; Handles split multi-byte CJK BPE pieces cleanly with zero extra GPU work.
(def (%make-rt-tok-piece-str-fn rt-opt)
  (and (vector? rt-opt) (fx>= (vector-length rt-opt) 7)
       (let ((tok (vector-ref rt-opt 3))
             (cln (vector-ref rt-opt 6))
             (raw (make-u8vector 256 0))
             (acc (make-u8vector 256 0))
             (alen 0))
         (and tok
              (lambda (tid)
                (let ((rlen (fxmin (tok-decode-piece-into-u8! tok tid raw) (u8vector-length raw))))
                  (if (fx<= rlen 0)
                    ""
                    (let-values (((src slen)
                                  (if (procedure? cln)
                                    (cln raw rlen)
                                    (values raw rlen))))
                      (let ((n (fxmin slen (fx- 256 alen))))
                        (when (fx> n 0)
                          (subu8vector-move! src 0 n acc alen)
                          (set! alen (fx+ alen n)))
                        (if (fx<= alen 0)
                          ""
                          (with-catch
                            (lambda (_e)
                              (when (fx>= alen 64) (set! alen 0))
                              "")
                            (lambda ()
                              (let ((s (utf8->string acc 0 alen)))
                                (set! alen 0)
                                s)))))))))))))

(def (%ensure-causal-policy-envelope-registered!)
  (unless (policy-envelope-lookup 'causal-anti-collapse)
    (let* ((cac    (.@ FullRtWorkerFeatures. causal-anti-collapse))
           (tuples ((.@ cac tunable-field-tuples)))
           (specs  (map (lambda (t)
                          (make-policy-field-spec
                            (car t) (cadr t) (caddr t) (cadddr t) (car (cddddr t))))
                        tuples))
           (cell   (create-policy-envelope-cell
                     'causal-anti-collapse
                     specs
                     +causal-sealed-json-keys+
                     CausalAntiCollapseSealedCore.
                     on-change: (lambda (al)
                                  (let ((ht (make-hash-table)))
                                    (for-each (lambda (p) (hash-put! ht (car p) (cdr p))) al)
                                    ((.@ cac apply-json-patch!) ht))))))
      (policy-envelope-register! cell)))
  (void))

(def (%make-live-mtp-slot rt prog)
  (let ((draft-fn (and rt (model-session-mtp-draft-fn rt))))
    (and draft-fn
         (epistemic-session-mtp-roi-admissible? prog)
         ((.@ (.@ FullRtWorkerFeatures. jacobi-lookahead) make-sub-ms-slot)
          (lambda (anchor-tok out-toks max-j)
            (let ((xs (draft-fn anchor-tok max-j)))
              (let lp ((cur xs) (i 0))
                (if (or (null? cur) (fx>= i max-j))
                  i
                  (begin
                    (s32vector-set! out-toks i (:- (car cur) :fixnum))
                    (lp (cdr cur) (fx+ i 1)))))))
          (lambda (committed-toks n-acc)
            (when (fx> n-acc 0)
              (let ((tok-list (let lp ((i (fx- n-acc 1)) (acc '()))
                                (if (fx< i 0) acc
                                  (lp (fx- i 1) (cons (s32vector-ref committed-toks i) acc))))))
                (model-session-mtp-advance! rt n-acc (fxmax 0 (fx- n-acc 1)) tok-list))))
          (lambda () (void))))))

(def (full-rt-wave-session-ensure! prog tenc tjb-opt eos-ids (rt-opt #f))
  (let ((jl  (.@ FullRtWorkerFeatures. jacobi-lookahead))
        (hit (concurrent-table-ref +full-rt-wave-session-cache+ prog #f)))
    (if hit
      (begin
        (when ((.@ jl trace-jit?) tjb-opt)
          ((.@ jl trace-jit-set-eos-ids!) tjb-opt eos-ids)
          (when rt-opt ((.@ jl trace-jit-set-cjk-flags-fn!) tjb-opt (%make-rt-cjk-tok-flags-fn rt-opt))))
        hit)
      (let* ((prn  ((.@ jl ensure-q6k-pruner!) prog))
             (mtp  (%make-live-mtp-slot rt-opt prog))
             (jdrv ((.@ jl create-device-driver) prog tenc max-j: 0 init-budget: 0 pruner-opt: prn sub-ms-slot: mtp))
             (_bp  (when (and rt-opt mtp)
                     ((.@ jl device-set-b1-presync-fn!) jdrv (lambda (tk) (model-session-mtp-sync-b1-pre! rt-opt tk)))
                     ((.@ jl device-set-non-mtp-postsync-fn!) jdrv
                       (lambda (out-acc n-acc pos0)
                         (model-session-mtp-prefill-chunk! rt-opt out-acc (fx- n-acc 1) pos0 (fx- n-acc 1))))))
             (ecb  ((.@ jl create-context-bridge) prog pruner-opt: prn))
             (ws   ((.@ jl create-epistemic-session) jdrv trace-jit-opt: tjb-opt epistemic-ctx-opt: ecb)))
        (when ((.@ jl trace-jit?) tjb-opt)
          ((.@ jl trace-jit-set-eos-ids!) tjb-opt eos-ids)
          (when rt-opt ((.@ jl trace-jit-set-cjk-flags-fn!) tjb-opt (%make-rt-cjk-tok-flags-fn rt-opt))))
        (let ((df (full-rt-dflash-cache-ref prog)))
          (when ((.@ jl dflash-engine?) df)
            ;; Always bind DFlash to `ws`'s live `entropy-tree-governor` (never an orphan default).
            ((.@ jl dflash-set-governor!) df ((.@ jl pb-entropy-gov) ws))
            ((.@ jl pb-attach-dflash!) ws df)))
        (concurrent-table-set! +full-rt-wave-session-cache+ prog ws)
        ws))))

(def (full-rt-wave-session-preseed-async! prog prompt-ids) => :boolean
  (let ((ws (and prog (pair? prompt-ids)
                 (concurrent-table-ref +full-rt-wave-session-cache+ prog #f))))
    (if (not ws)
      #f
      (let* ((jl  (.@ FullRtWorkerFeatures. jacobi-lookahead))
             (ecb ((.@ jl pb-epistemic-ctx) ws))
             (n   (length prompt-ids))
             (pfx (fxmax 0 (fx- n 1))))
        (if (fx<= pfx 0)
          #f
          (begin
            ;; Reset epistemic-context turn state strictly BEFORE dispatching Actor lane 3 (`PO-1`).
            (when ((.@ jl context-bridge?) ecb)
              ((.@ jl context-bridge-begin-turn!) ecb))
            ;; `ST-4`: Overlap read-only FR-Spec tail planning on `WSDeque` Actors WITH
            ;; Metal GPU prefill so post-prefill `dflash-refresh-frspec!` does `0.0 ms` host scan!
            (let ((df (full-rt-dflash-cache-ref prog)))
              (when (and ((.@ jl dflash-engine?) df) ((.@ jl dflash-has-weights?) df))
                ((.@ jl dflash-preplan-frspec-async!) df prompt-ids)))
            (and ((.@ jl pb-seed-tokens-async!) ws prompt-ids pfx) #t)))))))

(def (full-rt-wave-session-stats prog)
  (let ((ws (and prog (concurrent-table-ref +full-rt-wave-session-cache+ prog #f))))
    (and ws ((.@ (.@ FullRtWorkerFeatures. jacobi-lookahead) pb-stats) ws))))

(def (full-rt-wave-session-entropy-gov prog)
  (let ((ws (and prog (concurrent-table-ref +full-rt-wave-session-cache+ prog #f))))
    (and ws ((.@ (.@ FullRtWorkerFeatures. jacobi-lookahead) pb-entropy-gov) ws))))

(def +full-rt-horizon-ngram-ring-cache+ (make-concurrent-table 16 eq? eq?-hash))

(def (%full-rt-ensure-horizon-ring! prog)
  (and prog
       (let ((hit (concurrent-table-ref +full-rt-horizon-ngram-ring-cache+ prog #f)))
         (if hit
           (begin ((.@ (.@ FullRtWorkerFeatures. cjk-stability) horizon-advance-turn!) hit) hit)
           (let ((r ((.@ (.@ FullRtWorkerFeatures. cjk-stability) create-horizon-ring))))
             (concurrent-table-set! +full-rt-horizon-ngram-ring-cache+ prog r)
             r)))))

(def (full-rt-wave-session-stability-stats prog)
  (let ((br (and prog (concurrent-table-ref +full-rt-stability-bridge-cache+ prog #f))))
    (and br ((.@ (.@ FullRtWorkerFeatures. dynamical-stability) stats) br))))

;; Opt-in / profile-driven live stability bridge resolver:
;; automatically activates for abliterated/uncensored `Profiles.Inference` models
;; under Dynamic Config `auto-enable-abliterated: #t`, returning `#f` with zero
;; allocation on standard models (or when disabled via Dynamic Config).
(def (%full-rt-ensure-stability-bridge! prog stab-br-opt (profile-id-opt #f))
  (cond
    (stab-br-opt stab-br-opt)
    ((active-serve-dynamical-stability-enabled-for-profile? profile-id-opt)
     (let* ((ds   (.@ FullRtWorkerFeatures. dynamical-stability))
            (hit  (and prog (concurrent-table-ref +full-rt-stability-bridge-cache+ prog #f)))
            (br   (or hit ((.@ ds create))))
            (desc (active-serve-dynamical-stability-desc)))
       (when (and (not hit) prog)
         (concurrent-table-set! +full-rt-stability-bridge-cache+ prog br))
       (when desc
         ((.@ ds sync-config-desc!) br desc))
       ((.@ ds reset!) br 0)
       br))
    (else #f)))

;; Single-pass entropy sensor read (`extraForwardWaves == 0`, `cpuLayerSyncs == 0`).
(def (%full-rt-sensor-info-exhausted? c4-opt) => :boolean
  (let ((sens (and (c4-rewriter-stack? c4-opt)
                   (c4-rewriter-stack-active-logit-entropy-sensor c4-opt))))
    (if (logit-entropy-sensor? sens)
      (let* ((st (logit-entropy-sensor-stats sens))
             (hp (and (list? st) (assq 'last-wave-spine-h st)))
             (hv (and hp (cdr hp))))
        (and (real? hv) (finite? hv) (fl< (exact->inexact hv) 0.05)))
      #f)))

;; Model-agnostic CJK stability observer builder (`SB-34b` / `SB-35`):
;; composes `FullRtWorkerFeatures. cjk-stability` with `Std.Cjk` token flags and
;; `Profiles.Config` + `Profiles.Inference` policy across ALL uncensored models.
(def (%full-rt-make-cjk-stability-observer rt-opt profile-id-opt)
  (let* ((cjk  (.@ FullRtWorkerFeatures. cjk-stability))
         (desc (active-serve-dynamical-stability-desc))
         (pol  ((.@ cjk config-desc->policy) desc))
         (prof (full-rt-resolve-profile-obj profile-id-opt))
         (cjk? (or (not prof) (model-profile-cjk-stability-enabled? prof))))
    ((.@ cjk create-observer)
     policy: pol
     tok-flags-fn: (and cjk? (%make-rt-cjk-tok-flags-fn rt-opt)))))

(def (%seed-context-bridge-turn! ws rt-opt tg-opt em-st-opt (hist-ids '()) (seed-fn #f) (preseeded? #f)) => :void
  (let* ((jl  (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (ecb ((.@ jl pb-epistemic-ctx) ws)))
    (when ((.@ jl context-bridge?) ecb)
      ;; `PO-1` single-seed conservation: NEVER call `context-bridge-seed-prompt!` a
      ;; second time here (it is seeded ONCE inside `pb-session-seed-tokens-async!`),
      ;; and skip `context-bridge-begin-turn!` when early GPU-prefill-overlapped preseed
      ;; already initialized & seeded `ecb`!
      (unless preseeded?
        ((.@ jl context-bridge-begin-turn!) ecb))
      ;; Propagate model-blind `</think>` close delimiter from `think-oopp` into fact-skeleton drafter.
      (when tg-opt
        (let ((ctoks ((.@ (.@ FullRtWorkerFeatures. think-oopp) close-toks) tg-opt)))
          (when (pair? ctoks)
            ((.@ jl context-bridge-set-thought-delimiters!) ecb -1 (:- (car ctoks) :fixnum)))))
      ;; Seed bounded ICS salient archive snippets (`<= 3` snippets, `<= 2048` chars total) into
      ;; `FactSkeletonDrafter` (`active-facts > 0`) & pre-tail `SuffixWindowTreeDrafter` so
      ;; verbatim symbols archived by ICS draft at `0.00 ms` observer cost!
      (when (and rt-opt em-st-opt)
        (let* ((icf    (.@ FullRtWorkerFeatures. idwr-context-folding))
               (asnips ((.@ icf salient-archive-texts) em-st-opt))
               ;; `ST-4` (`focalFactsAsyncDeferAdmissible`): when ICS performed zero archival
               ;; (`asnips = '()`) AND early prefill-overlapped `WSDeque` corpus seeding is
               ;; already in flight (`preseeded? = #t`), skip synchronous `pb-await-seed!` +
               ;; `model-session-encode-text` on 2048-char `focal-texts` before Wave 0!
               (defer? ((.@ jl focal-facts-async-defer-admissible?) (length asnips) preseeded?))
               (snips  (cond
                         ((pair? asnips) asnips)
                         (defer? '())
                         (else
                          (let ((ft ((.@ icf focal-texts) em-st-opt)))
                            (if (and (pair? ft) (string? (car ft)))
                              (let* ((s (:- (car ft) :string))
                                     (n (string-length s)))
                                (if (fx>= n 24)
                                  (list (if (fx> n 2048) (substring s 0 2048) s))
                                  '()))
                              '()))))))
          (when (pair? snips)
            ((.@ jl pb-await-seed!) ws)
            (let* ((enc-fn (lambda (s) (model-session-encode-text rt-opt s)))
                   (fspecs (map (lambda (txt) (vector "default" #t #f #f txt)) snips)))
              ((.@ jl context-bridge-seed-focal-facts!) ecb "default" fspecs enc-fn clear-prev?: #f)
              ;; Also seed archived snippet tokens into suffix-tree BEFORE `hist-ids` so rolling
              ;; suffix ring tail remains strictly aligned to the live prompt tail!
              (when (and (pair? asnips) (procedure? seed-fn))
                (for-each
                  (lambda (txt)
                    (let ((toks (model-session-encode-text rt-opt txt)))
                      (when (pair? toks)
                        ((.@ jl context-bridge-seed-grounded-nodes!)
                          ecb "default" (list (vector "default" #f #f toks)) clear-prev?: #f)
                        (seed-fn ws toks))))
                  asnips))))))))
  (void))

;; Lightweight CJK + dual-band sentence-loop stopper for sampled (`temp > 0`) turns
;; across ALL uncensored profiles (`SB-33b`, `SB-34b`, `SB-35`), delegating cleanly to
;; `Runtime.DynamicalStability`'s `cjk-stability` feature.
(def (full-rt-make-abliterated-loop-stopper (profile-id-opt #f) (rt-opt #f))
  (if (not (active-serve-dynamical-stability-enabled-for-profile? profile-id-opt))
    (values (lambda (_tk) (void)) (lambda () #f))
    (let* ((cjk  (.@ FullRtWorkerFeatures. cjk-stability))
           (desc (active-serve-dynamical-stability-desc))
           (pol  ((.@ cjk config-desc->policy) desc))
           (prof (full-rt-resolve-profile-obj profile-id-opt))
           (cjk? (or (not prof) (model-profile-cjk-stability-enabled? prof))))
      ((.@ cjk create-token-stopper)
       policy: pol
       tok-flags-fn: (and cjk? (%make-rt-cjk-tok-flags-fn rt-opt))))))

;; Run a greedy live streaming turn through `EpistemicWaveSession` (`pb-session-step!`).
;; Returns `(vector emitted waves draft-proposed draft-accepted elapsed-ms)` —
(def (%str-has-nonws? s)
  (if (not (string? s))
    #f
    (let ((n (string-length s)))
      (let lp ((i 0))
        (if (fx>= i n)
          #f
          (let ((c (string-ref s i)))
            (if (or (char=? c #\space) (char=? c #\newline)
                    (char=? c #\return) (char=? c #\tab))
              (lp (fx+ i 1))
              #t)))))))

;; Greedy Stage-C Open-Span Speculative Runner (`EC-3` + `SMH-2b`):
;; returns a typed `OpenSpanRunnerIface` backed by the warm persistent `EpistemicWaveSession`
;; for BOTH pure-attention + DFlash (`Gemma-4-26B`) AND recurrent GDN + native MTP (`Qwen4-35B-A3B`).
(def (full-rt-wave-session-make-open-span-runner rt prog (temp : :flonum))
  (let* ((temp-milli (inexact->exact (round (fl* (flmax 0.0 temp) 1000.0))))
         (has-rec?   (and (gpu-prog-has-recurrent? prog) #t))
         (has-df?    (and (full-rt-wave-session-dflash-active? prog) #t))
         (has-mtp?   (and rt (model-session-mtp-draft-fn rt)
                          (epistemic-session-mtp-roi-admissible? prog) #t)))
    (if (not (open-span-wave-runner-admissible? temp-milli has-df? has-rec? has-mtp?))
      #f
      (let* ((jl     (.@ FullRtWorkerFeatures. jacobi-lookahead))
             (tenc   (and (vector? rt) (fx> (vector-length rt) 14) (vector-ref rt 14)))
             (ws     (and tenc (full-rt-wave-session-ensure! prog tenc #f (model-session-eos-ids rt) rt)))
             (df     (and has-df? (full-rt-dflash-cache-ref prog)))
             (df-ok? (and df ((.@ jl dflash-engine?) df) ((.@ jl dflash-has-weights?) df) #t)))
        (and ws (or df-ok? has-mtp?)
             (let ((step! (.@ jl pb-step!))
                   (beg!  (.@ jl pb-begin-turn!))
                   (fls!  (.@ jl pb-flush!))
                   (sync! (.@ jl dflash-sync-prefill-context!))
                   (rb!   (.@ jl dflash-rollback-ctx!))
                   (att!  (.@ jl pb-attach-dflash!))
                   (agrm! (.@ jl pb-attach-grammar!))
                   (sgov! (.@ jl dflash-set-governor!))
                   (egov  ((.@ jl pb-entropy-gov) ws))
                   (acc   (make-s32vector 64 0))
                   (inited? #f)
                   (last-w-pos0 0))
               (make-closure-open-span-runner-iface
                 ;; `init-prompt!`: eager turn-entry grounding BEFORE Stage B overwrites `tap_mh_f16`.
                 (lambda ()
                   (let ((p0 (:- (gpu-prog-pos prog) :fixnum)))
                     (set! inited? #t)
                     (set! last-w-pos0 p0)
                     ((.@ jl pb-set-escape-directive!) ws '() 0 -1 14.0)
                     ((.@ jl pb-set-post-close-ban-toks!) ws '())
                     ((.@ jl pb-set-eos-exclude-toks!) ws (model-session-eos-ids rt))
                     ((.@ jl pb-set-in-think-eos-redirect!) ws -1)
                     ((.@ jl pb-attach-streaming-ast!) ws #f)
                     (agrm! ws #f #f #f)
                     (when df-ok? (sgov! df egov) (att! ws df))
                     (beg! ws)
                     (let ((pids (model-session-last-prompt-ids rt)))
                       (when (pair? pids)
                         ((.@ jl pb-seed-tokens-async!) ws pids)
                         (when df-ok? ((.@ jl dflash-refresh-frspec!) df pids))))
                     (when df-ok? (rb! df p0) (sync! df))
                     0))
                 ;; `pre-delta!`: pre-delta `blk.N` MTP sync BEFORE Stage A/B overwrites `main-b-h4`.
                 (lambda (first-tok)
                   (when (and has-mtp? (fx>= first-tok 0))
                     (model-session-mtp-sync-b1-pre! rt first-tok))
                   0)
                 ;; `sync-mtp-delta!`: post-delta `blk.N` MTP chunk sync (`base-pos + 1 == main-pos`).
                 (lambda (pos0 toks)
                   (when (and has-mtp? (pair? toks))
                     (let* ((del-n (length toks))
                            (mc    (fx- del-n 1)))
                       (if (fx> mc 0)
                         (let ((min2 (make-s32vector mc 0)))
                           (let lp-m ((xs (cdr toks)) (j 0))
                             (when (and (pair? xs) (fx< j mc))
                               (s32vector-set! min2 j (:- (car xs) :fixnum))
                               (lp-m (cdr xs) (fx+ j 1))))
                           (model-session-mtp-prefill-chunk! rt min2 mc pos0 (fx- del-n 1)))
                         (model-session-mtp-prefill-chunk! rt '#s32() 0 pos0 0))))
                   0)
                 ;; `sync-kv!`: eager per-pass incremental DFlash grounding.
                 (lambda () (when df-ok? (sync! df)) 0)
                 ;; `rewind-to!`: `0-ULP` Stage-C boundary rewind via `recurrent-open-span-rewind-action`.
                 (lambda (rtgt)
                   (let* ((p0  (:- (gpu-prog-pos prog) :fixnum))
                          (act (recurrent-open-span-rewind-action
                                 has-rec? last-w-pos0 p0 rtgt
                                 (and (gpu-program-recur-inputs-saved? prog) #t)
                                 (:- (gpu-program-recur-wave-B prog) :fixnum))))
                     (case act
                       ((none) #t)
                       ((kv-only)
                        (gpu-prog-set-pos! prog rtgt)
                        (when df-ok? (rb! df rtgt))
                        (when has-mtp? (model-session-mtp-rewind! rt (fxmax 0 (fx- rtgt 1)) -1))
                        #t)
                       ((recur-restore-zero)
                        (gpu-prog-set-pos! prog rtgt)
                        (gpu-prog-recur-restore! prog)
                        (when has-mtp? (model-session-mtp-rewind! rt rtgt 0))
                        #t)
                       ((recur-restore-replay)
                        (let ((keep (fx- rtgt last-w-pos0)))
                          (gpu-prog-set-pos! prog rtgt)
                          (gpu-prog-recur-restore-and-replay! prog keep)
                          (when has-mtp?
                            (model-session-mtp-rewind! rt (fxmax 0 (fx- rtgt 1)) (fxmax 0 (fx- keep 1))))
                          #t))
                       (else #f))))
                 ;; `run-span!`: Stage-C speculative open-span wave loop.
                 (lambda (cur-tok max-n on-tok! flush-wave! stop?-fn warm-continue? on-extra-tok!-opt)
                   (let ((p0 (:- (gpu-prog-pos prog) :fixnum)))
                     (when df-ok? (sgov! df egov) (att! ws df))
                     (agrm! ws #f #f #f)
                     (unless (or warm-continue? inited?) (beg! ws))
                     (when df-ok? (rb! df p0) (sync! df))
                     (let lp ((cur cur-tok) (em 0) (wvs 0))
                       (if (or (fx>= em max-n) (stop?-fn))
                         (begin
                           (fls! ws)
                           (when df-ok? (rb! df (:- (gpu-prog-pos prog) :fixnum)))
                           wvs)
                         (let ((rem (fxmax 1 (fxmin 16 (fx- max-n em)))))
                           (set! last-w-pos0 (:- (gpu-prog-pos prog) :fixnum))
                           (when has-rec? (gpu-prog-recur-snapshot! prog))
                           (let-values (((n-acc nanf _reg) (step! ws cur acc rem)))
                             (if (or (fx<= n-acc 0) (fx> nanf 0))
                               (begin
                                 (fls! ws)
                                 (when df-ok? (rb! df (:- (gpu-prog-pos prog) :fixnum)))
                                 (fx+ wvs 1))
                               (begin
                                 (let feed ((i 0))
                                   (when (fx< i n-acc)
                                     (if (stop?-fn)
                                       (when (procedure? on-extra-tok!-opt)
                                         (on-extra-tok!-opt (s32vector-ref acc i)))
                                       (on-tok! (s32vector-ref acc i)))
                                     (feed (fx+ i 1))))
                                 (flush-wave!)
                                 (if (stop?-fn)
                                   (begin
                                     (fls! ws)
                                     (when df-ok? (rb! df (:- (gpu-prog-pos prog) :fixnum)))
                                     (fx+ wvs 1))
                                   (lp (s32vector-ref acc (fx- n-acc 1)) (fx+ em n-acc) (fx+ wvs 1))))))))))))))))))

;; matching `full-rt-rpc.ss`'s telemetry contract.
(def (full-rt-wave-session-run-stream!
       prog tenc tjb-opt
       (eos-ids : :list)
       (first-in-tok : :fixnum)
       (hist-ids : :list)
       (max-tokens : :fixnum)
       (emit-token! : :procedure)
       (flush-wave! : :procedure)
       (stop-check-fn : :procedure)
       (broken-fn : :procedure)
       (rt-opt #f)
       (c4-opt #f)
       (tg-opt #f)
       (em-st-opt #f)
       (dflash-path-opt #f)
       (stab-br-opt #f)
       (profile-id-opt #f)
       (cb-opt #f)
       (on-think-close!-opt #f))
  (let* ((jl    (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (ws    (full-rt-wave-session-ensure! prog tenc tjb-opt eos-ids rt-opt))
         (df    (full-rt-wave-session-ensure-dflash! prog tenc dflash-path-opt rt-opt profile-id-opt ws))
         (egov  ((.@ jl pb-entropy-gov) ws))
         (sens  (and (c4-rewriter-stack? c4-opt)
                     (c4-rewriter-stack-active-logit-entropy-sensor c4-opt)))
         (cb    (and (entropy-certificate-bridge? cb-opt) cb-opt))
         (ds    (.@ FullRtWorkerFeatures. dynamical-stability))
         (cjkf  (.@ FullRtWorkerFeatures. cjk-stability))
         (cac   (.@ FullRtWorkerFeatures. causal-anti-collapse))
         (stab  (%full-rt-ensure-stability-bridge! prog stab-br-opt profile-id-opt))
         (stab-disp (and stab (build-turn-stability-dispatch jl ds cjkf cac)))
         (cobs  (and stab (%full-rt-make-cjk-stability-observer rt-opt profile-id-opt)))
         (hring (and stab (%full-rt-ensure-horizon-ring! prog)))
         (step! (.@ jl pb-step!))
         (seed! (.@ jl pb-seed-tokens!))
         (beg!  (.@ jl pb-begin-turn!))
         (fls!  (.@ jl pb-flush!))
         (df-ok? (and ((.@ jl dflash-engine?) df) #t))
         (df-eblk-fn (.@ jl dflash-entropy-blocked))
         (poll-rows-fn (.@ jl greedy-sensor-poll-rows))
         (pb-prn-nonce (.@ jl pb-pruner-wave-nonce))
         (pb-poll-prn! (.@ jl pb-poll-pruner-margin!))
         (last-prn-nonce (pb-prn-nonce ws))
         (pb-set-post-close! (.@ jl pb-set-post-close-ban-toks!))
         (pb-set-eos-redir!  (.@ jl pb-set-in-think-eos-redirect!))
         (ds-adv-egress!     (and stab (.@ ds advance-egress!)))
         (cac-obs-tok!       (and stab (.@ cac observe-token!)))
         (cac-obs-piece!     (and stab (.@ cac observe-piece!)))
         (cac-on-exit!       (and stab (.@ cac on-phase-exit!)))
         (s32b  (and (c4-rewriter-stack? c4-opt)
                     (let ((b (c4-rewriter-stack-super32-bank c4-opt)))
                       (and (super32-layer-bank? b) b))))
         (close-think-tok
                (if tg-opt
                  (let ((tk ((.@ (.@ FullRtWorkerFeatures. think-oopp) core-close-tok) tg-opt)))
                    (if (fx>= tk 0) tk
                      (let ((ct ((.@ (.@ FullRtWorkerFeatures. think-oopp) close-toks) tg-opt)))
                        (if (and (pair? ct) (fixnum? (car ct))) (:- (car ct) :fixnum) -1))))
                  -1))
         (in-think? (and (fx>= close-think-tok 0)
                         (if tg-opt ((.@ (.@ FullRtWorkerFeatures. think-oopp) in-think-phase?) tg-opt) #t)))
         (cgov  (and stab ((.@ cac create-session) in-think?)))
         (bf    (.@ FullRtWorkerFeatures. bpat-wave-solver))
         (bf-enter!          (.@ bf enter-wave!))
         (bf-leave!          (.@ bf leave-wave!))
         (bf-rec-tel!        (.@ bf record-telemetry!))
         (bslv  (%full-rt-ensure-bpat-solver! prog))
         (uma-geom (and bslv (%full-rt-capture-host-uma-geom)))
         (sir   (.@ FullRtWorkerFeatures. structured-ir-core))
         (ast-d ((.@ sir create-streaming-ast-drafter)))
         (ast-obs! (.@ sir streaming-ast-observe-token!))
         (kv-obs!  (.@ sir kv-observe-turn!))
         (kv-plen  (.@ sir kv-shared-prefix-len))
         (kv-snap  (and rt-opt (pair? hist-ids) ((.@ sir kv-lookup-for-prompt) hist-ids)))
         (ans-out  (open-output-string))
         (ans-chars-box (box 0))
         (finish-kv-observe!
           (lambda ()
             (when (and rt-opt (pair? hist-ids) (not (broken-fn)) (fx>= (unbox ans-chars-box) 8))
               (let ((dec-fn (lambda (ts)
                               (with-catch (lambda (_e) "")
                                 (lambda () (:- (model-session-decode-tokens->string rt-opt ts) :string))))))
                 (let-values (((ok? pkey _snap) (kv-obs! hist-ids (get-output-string ans-out) #f #f dec-fn)))
                   (when ok?
                     (let ((ep (current-error-port)))
                       (display (string-append "[kv-synth] synthesized soft-shadow POO grammar key=" (if (string? pkey) pkey "?") "\n") ep)
                       (force-output ep))))))))
         (_reg-pe0 (when cgov (%ensure-causal-policy-envelope-registered!)))
         (tok-piece-fn (and cgov (%make-rt-tok-piece-str-fn rt-opt)))
         (pc-bans   (if tg-opt ((.@ (.@ FullRtWorkerFeatures. think-oopp) post-close-ban-toks) tg-opt) '()))
         (forced-closed?    #f)
         (ans-emitted       0)
         (ans-nonws-emitted 0)
         (esc-used  0)
         (acc   (make-s32vector 64 0))
         (t0    (%now-ms))
         (b1-cnt 0) (b1-ms 0.0) (eb-cnt 0) (eb-ms 0.0) (sp-cnt 0) (sp-ms 0.0) (sp-regs '())
         (stab-ms 0.0) (emit-ms 0.0) (poll-ms-box (box 0.0))
         (wave-entropy-polled-box (box #f))
         (postwave-poll-req? (.@ jl postwave-entropy-poll-required?))
         (poll-silicon-entropy!
           (lambda ((rows-n : :fixnum))
             (set-box! wave-entropy-polled-box #t)
             (let ((tp0 (%now-ms)))
               (when (and (or (logit-entropy-sensor? sens) cb egov) (or cb egov))
                 (let-values (((fresh? _mx sh mm)
                               (if (logit-entropy-sensor? sens)
                                 (logit-entropy-sensor-poll-wave! sens rows-n)
                                 (values #f 0.0 0.0 0.0))))
                   (if fresh?
                     (let ((hm (silicon-entropy-sanitize-mbits (flfinite? sh) (inexact->exact (round (fl* sh 1000.0)))))
                           (mg (if (and (flfinite? mm) (fl>= mm 0.0)) (inexact->exact (round (fl* mm 1000.0))) 0)))
                       (when egov (entropy-governor-observe-silicon-entropy! egov sh))
                       (when cb (entropy-certificate-bridge-observe-wave! cb #t hm mg)))
                     (let-values (((pf? ph pm pnonce) (pb-poll-prn! ws last-prn-nonce)))
                       (if pf?
                         (begin
                           (set! last-prn-nonce pnonce)
                           (let ((hm (silicon-entropy-sanitize-mbits (flfinite? ph) (inexact->exact (round (fl* ph 1000.0)))))
                                 (mg (if (and (flfinite? pm) (fl>= pm 0.0)) (inexact->exact (round (fl* pm 1000.0))) 0)))
                             (when egov (entropy-governor-observe-silicon-entropy! egov ph))
                             (when cb (entropy-certificate-bridge-observe-wave! cb #t hm mg))))
                         (when (and (logit-entropy-sensor? sens) cb)
                           (entropy-certificate-bridge-observe-wave! cb #f 0 0)))))))
               (set-box! poll-ms-box (fl+ (:- (unbox poll-ms-box) :flonum) (flmax 0.0 (fl- (%now-ms) tp0)))))))
         (log-decode-timing!
           (lambda (em wv)
             (let* ((tot (flmax 0.01 (fl- (%now-ms) t0)))
                    (ep  (current-error-port))
                    (dfs (and df-ok? ((.@ jl dflash-stats) df)))
                    (dfg (lambda (k d) (let ((p (and (list? dfs) (assq k dfs)))) (if p (cdr p) d)))))
               (display
                 (string-append
                   "[decode-timing] em=" (number->string em)
                   " waves=" (number->string wv)
                   " tot=" (number->string (inexact->exact (round tot))) "ms"
                   " b1=" (number->string b1-cnt) "/" (number->string (inexact->exact (round b1-ms))) "ms"
                   " eblk=" (number->string eb-cnt) "/" (number->string (inexact->exact (round eb-ms))) "ms"
                   " spec=" (number->string sp-cnt) "/" (number->string (inexact->exact (round sp-ms))) "ms"
                   (if (pair? sp-regs)
                     (string-append " sp_regs=" (let lp-r ((xs (reverse sp-regs)) (acc ""))
                                                  (if (null? xs) acc
                                                    (lp-r (cdr xs)
                                                          (string-append acc (if (fx> (string-length acc) 0) "," "")
                                                                         (symbol->string (car xs)))))))
                     "")
                   " pipe=inline"
                   " stab=" (number->string (inexact->exact (round stab-ms))) "ms"
                   " emit=" (number->string (inexact->exact (round emit-ms))) "ms"
                   " poll=" (number->string (inexact->exact (round (:- (unbox poll-ms-box) :flonum)))) "ms"
                   (if (list? dfs)
                     (string-append
                       " df_roi_skip=" (number->string (dfg 'roi-skips 0))
                       " df_pf=" (number->string (dfg 'prefetch-hits 0)) "/" (number->string (dfg 'prefetch-discards 0))
                       " df_cal=" (number->string (dfg 'diff-cal-q16 0)))
                     "")
                   "\n")
                 ep)
               (force-output ep)))))
    ((.@ jl pb-set-escape-directive!) ws '() 0 -1 14.0)
    ((.@ jl pb-set-post-close-ban-toks!) ws (if in-think? '() pc-bans))
    ((.@ jl pb-set-eos-exclude-toks!) ws eos-ids)
    ((.@ jl pb-set-in-think-eos-redirect!) ws (if in-think? close-think-tok -1))
    ((.@ jl pb-attach-streaming-ast!) ws ast-d)
    ;; `SG-5`: Attach ROI-synthesized KV-cache POO grammar strictly in `0-ULP`
    ;; soft-shadow mode (`hard-r1? = #f`) when this KV prefix has repeated JSON shape.
    (if kv-snap
      (let ((bpe ((.@ sir make-bpe-codec)
                  (lambda (s) (model-session-encode-text rt-opt s))
                  (lambda (ts) (model-session-decode-tokens->string rt-opt ts)))))
        (let-values (((g-if g-raw) ((.@ sir make-lr-oracle) kv-snap bpe)))
          ((.@ jl pb-attach-grammar!) ws g-if #f g-raw)
          (let ((ep (current-error-port)))
            (display "[kv-synth] attached soft-shadow POO grammar (hard-r1=#f, 0-ULP)\n" ep)
            (force-output ep))))
      ((.@ jl pb-attach-grammar!) ws #f #f #f))
    (beg! ws)
    ;; `PO-1`: If `full-rt-rpc.ss` already dispatched GPU-prefill-overlapped `WSDeque`
    ;; corpus seeding for this exact `hist-ids` signature, skip redundant re-seeding
    ;; completely (`0.00 ms` on TTFT!); otherwise launch async seeding overlapped with Wave 0!
    (let ((preseeded? (and (pair? hist-ids) ((.@ jl pb-seed-sig-matches?) ws hist-ids))))
      (%seed-context-bridge-turn! ws rt-opt tg-opt em-st-opt hist-ids seed! preseeded?)
      (when (and (pair? hist-ids) (not preseeded?))
        ((.@ jl pb-seed-tokens-async!) ws hist-ids)))
    (when (and df-ok? ((.@ jl dflash-has-weights?) df))
      ((.@ jl dflash-set-governor!) df ((.@ jl pb-entropy-gov) ws))
      ((.@ jl pb-attach-dflash!) ws df)
      ((.@ jl dflash-rollback-ctx!) df (:- (gpu-prog-pos prog) :fixnum))
      (when (pair? hist-ids) ((.@ jl dflash-refresh-frspec!) df hist-ids))
      ;; Ground any remaining prompt tail (`min(gap, last-tap-rows)`) in ONE CB.
      ((.@ jl dflash-sync-prefill-context!) df))
    (dynamic-wind
      (lambda ()
        ((.@ jl pb-attach-entropy-sync!) ws
          (lambda (n-acc)
            (poll-silicon-entropy! (poll-rows-fn n-acc n-acc))))
        ;; Demand-driven Super32 sync strictly on actual `B == 1` waves (`Q6kContiguousBurstZeroModGqaAndB1TapeIsolationLaw.lean`).
        ((.@ jl pb-attach-b1-prepare!) ws
          (and s32b
               (lambda (p)
                 (when (and (fx>= p 1024)
                            (super32-layer-bank-has-admissible-layer? (:- s32b super32-layer-bank) p))
                   (super32-layer-bank-prepare-wave! (:- s32b super32-layer-bank) p 1 tenc: tenc))))))
      (lambda ()
        (if (actor-wave-pipeline-runtime-enabled?)
          (run-three-stage-actor-wave-pipeline!
            (make-actor-wave-pipeline-env
              prog tenc tjb-opt
              ws df df-ok? sens cb
              stab stab-disp cobs hring cgov
              ds-adv-egress! cac-obs-tok! cac-obs-piece! cac-on-exit! (and stab (.@ cac stats))
              bslv uma-geom s32b ast-d (lambda () ast-obs!)
              jl bf
              eos-ids first-in-tok max-tokens
              in-think? close-think-tok pc-bans
              tok-piece-fn
              emit-token! flush-wave! stop-check-fn broken-fn
              (lambda () (%full-rt-sensor-info-exhausted? c4-opt))
              poll-silicon-entropy! poll-rows-fn postwave-poll-req?
              %full-rt-refresh-bpat-plan!
              wave-entropy-polled-box
              ans-out ans-chars-box
              finish-kv-observe!
              worker-set-live-causal-stats! worker-set-live-bpat-stats!
              poll-ms-box
              on-think-close!-opt))
    (let lp ((cur first-in-tok :- :fixnum)
             (emitted 0 :- :fixnum)
             (waves 0 :- :fixnum)
             (d-prop 0 :- :fixnum)
             (d-acc 0 :- :fixnum))
      (let* ((pos  (:- (gpu-prog-pos prog) :fixnum))
             (mseq (:- (gpu-prog-max-seq prog) :fixnum)))
        (if (or (fx>= emitted max-tokens)
                (fx>= (fx+ pos 1) mseq)
                (broken-fn)
                (stop-check-fn)
                (not (exec-residency-current-decode-wave-admit?)))
          (begin
            (fls! ws)
            (when ((.@ jl trace-jit?) tjb-opt)
              ((.@ jl trace-jit-flush-tail!) tjb-opt))
            (when cgov (worker-set-live-causal-stats! ((.@ cac stats) cgov)))
            (when (and bslv (fx> waves 0))
              (worker-set-live-bpat-stats! ((.@ bf stats) bslv)))
            (finish-kv-observe!)
            (log-decode-timing! emitted waves)
            (vector emitted waves d-prop d-acc (flmax 0.01 (fl- (%now-ms) t0))))
          (let ((rem (fxmax 1 (fxmin 32 (fx- max-tokens emitted)))))
            (when bslv (bf-enter! bslv))
            (let ((tw0 (%now-ms))
                  (eb0 (if df-ok? (df-eblk-fn df) 0)))
            (set-box! wave-entropy-polled-box #f)
            (let-values (((n-acc nanf _reg) (step! ws cur acc rem)))
              (let ((tw1 (%now-ms))
                    (eb1 (if df-ok? (df-eblk-fn df) 0)))
                (let ((dms (flmax 0.0 (fl- tw1 tw0))))
                  (cond
                    ((and (eq? _reg 'direct-b1) (fx> eb1 eb0))
                     (set! eb-cnt (fx+ eb-cnt 1)) (set! eb-ms (fl+ eb-ms dms)))
                    ((eq? _reg 'direct-b1)
                     (set! b1-cnt (fx+ b1-cnt 1)) (set! b1-ms (fl+ b1-ms dms)))
                    (else
                     (set! sp-cnt (fx+ sp-cnt 1)) (set! sp-ms (fl+ sp-ms dms))
                     (when (fx<= sp-cnt 6) (set! sp-regs (cons _reg sp-regs))))))
                (when bslv
                  (let ((w-us (fxmax 1 (inexact->exact (round (fl* (flmax 0.001 (fl- tw1 tw0)) 1000.0))))))
                    (bf-leave! bslv)
                    (bf-rec-tel! bslv 0 0 0 (fxmax 0 n-acc) w-us 0 (fx* (fxmax 0 n-acc) 1000) 64)
                    (when (fx= (fxand waves 15) 0)
                      (%full-rt-refresh-bpat-plan! prog bslv (fxmax 1 n-acc) uma-geom))))
                (let ((ts0 (%now-ms)))
              (if (or (fx<= n-acc 0) (fx> nanf 0))
                (begin
                  (fls! ws)
                  (when ((.@ jl trace-jit?) tjb-opt)
                    ((.@ jl trace-jit-flush-tail!) tjb-opt))
                  (vector emitted waves d-prop d-acc (flmax 0.01 (fl- (%now-ms) t0))))
                ;; Pre-Egress Stability Ordering (`turn-stability-stepper.ss`):
                ;; Evaluate `Runtime.DynamicalStability` + `CjkLoopObserver` +
                ;; `ReasoningCausalAntiCollapse` + strided residual tap observer
                ;; STRICTLY BEFORE `emit-token!` / `flush-wave!`.
                (let-values (((eff-n stop-by-stability? next-esc next-fc)
                              (if stab
                                (full-rt-step-decode-wave-stability!
                                  prog ws df sens stab cobs hring cgov
                                  stab-disp
                                  acc n-acc emitted waves
                                  in-think? close-think-tok eos-ids
                                  esc-used forced-closed?
                                  (lambda () (%full-rt-sensor-info-exhausted? c4-opt)))
                                (values n-acc #f esc-used forced-closed?))))
                  (set! esc-used next-esc)
                  (set! forced-closed? next-fc)
                  (let ((ts1 (%now-ms)))
                    (set! stab-ms (fl+ stab-ms (flmax 0.0 (fl- ts1 ts0))))
                    (let* ((spec-n  (fxmax 0 (fx- eff-n 1)))
                           (next-dp (fx+ d-prop (fxmax 0 (fx- n-acc 1))))
                           (next-da (fx+ d-acc spec-n)))
                      (let scan ((i 0 :- :fixnum) (em emitted :- :fixnum))
                        (if (fx>= i eff-n)
                          (begin
                            (flush-wave!)
                            (let ((tp0 (%now-ms)))
                              (set! emit-ms (fl+ emit-ms (flmax 0.0 (fl- tp0 ts1))))
                              ;; Fallback post-wave entropy poll strictly iff pre-commit sync did not run
                              ;; (`PreCommitEntropySyncCalmEwmaAndRobustT1Law.lean`: exactly-once invariant).
                              (when (postwave-poll-req? (unbox wave-entropy-polled-box))
                                (poll-silicon-entropy! (poll-rows-fn eff-n n-acc))))
                          (when stab
                            (ds-adv-egress! stab em))
                          (if stop-by-stability?
                            (if (and in-think? (fx>= close-think-tok 0) (fx< (fx+ em 2) max-tokens))
                              (begin
                                (set! in-think? #f)
                                (set! forced-closed? #t)
                                (pb-set-eos-redir! ws -1)
                                (when cgov (cac-on-exit! cgov))
                                (let ((eff-pc (if (pair? eos-ids) (append pc-bans eos-ids) pc-bans)))
                                  (when (pair? eff-pc)
                                    (pb-set-post-close! ws eff-pc)))
                                (emit-token! close-think-tok)
                                (flush-wave!)
                                (when stab (ds-adv-egress! stab (fx+ em 1)))
                                (lp close-think-tok (fx+ em 1) (fx+ waves 1) next-dp next-da))
                              (begin
                                (fls! ws)
                                (when ((.@ jl trace-jit?) tjb-opt)
                                  ((.@ jl trace-jit-flush-tail!) tjb-opt))
                                (finish-kv-observe!)
                                (log-decode-timing! em (fx+ waves 1))
                                (vector em (fx+ waves 1) next-dp next-da
                                        (flmax 0.01 (fl- (%now-ms) t0)))))
                            (lp (s32vector-ref acc (fx- eff-n 1))
                                em (fx+ waves 1) next-dp next-da)))
                        (let ((tk (s32vector-ref acc i)))
                          (when (and (fx>= close-think-tok 0) (fx= tk close-think-tok))
                            (set! in-think? #f)
                            (pb-set-eos-redir! ws -1)
                            ;; Surgically rehabilitate all stale think-phase bans across phase boundary.
                            (when cgov (cac-on-exit! cgov))
                            ;; Arm structural empty-answer EOS barrier until >= 8 non-whitespace Answer
                            ;; tokens are emitted so `\n\n<eos>` right after `</think>` / `<channel|>` never
                            ;; collapses the turn to an empty answer.
                            (let ((eff-pc (if (and (fx< ans-nonws-emitted 8) (pair? eos-ids))
                                            (append pc-bans eos-ids)
                                            pc-bans)))
                              (when (pair? eff-pc)
                                (pb-set-post-close! ws eff-pc))))
                          (if (memv tk eos-ids)
                            (if (and in-think? (fx>= close-think-tok 0) (fx< (fx+ em 2) max-tokens))
                              ;; Never terminate with `closed=False, hanzi=0` on premature `<eos>` inside `<think>`:
                              ;; close `<think>` cleanly, rehabilitate think-phase bans, and continue into Answer!
                              (begin
                                (set! in-think? #f)
                                (set! forced-closed? #t)
                                (pb-set-eos-redir! ws -1)
                                (when cgov (cac-on-exit! cgov))
                                (let ((eff-pc (if (pair? eos-ids) (append pc-bans eos-ids) pc-bans)))
                                  (when (pair? eff-pc)
                                    (pb-set-post-close! ws eff-pc)))
                                (emit-token! close-think-tok)
                                (flush-wave!)
                                (when stab (ds-adv-egress! stab (fx+ em 1)))
                                (lp close-think-tok (fx+ em 1) (fx+ waves 1) next-dp next-da))
                              (begin
                                (flush-wave!)
                                (when stab
                                  (ds-adv-egress! stab em))
                                (fls! ws)
                                (when ((.@ jl trace-jit?) tjb-opt)
                                  ((.@ jl trace-jit-flush-tail!) tjb-opt))
                                (finish-kv-observe!)
                                (log-decode-timing! em (fx+ waves 1))
                                (vector em (fx+ waves 1) next-dp next-da
                                        (flmax 0.01 (fl- (%now-ms) t0)))))
                            (begin
                              ;; Single-pass UTF-8 token decode: reuse the decoded piece returned by
                              ;; `emit-token!` when available (`0` duplicate tokenizer decodes per token!).
                              (when cgov (cac-obs-tok! cgov tk))
                              (let* ((em-pc (emit-token! tk))
                                     (pc    (cond ((string? em-pc) em-pc)
                                                  (tok-piece-fn (tok-piece-fn tk))
                                                  (else ""))))
                                (when (fx> (string-length pc) 0)
                                  (ast-obs! ast-d tk pc))
                                (when (and (not in-think?) (fx> (string-length pc) 0))
                                  (let ((ac (unbox ans-chars-box)))
                                    (when (fx< ac 4096)
                                      (display pc ans-out)
                                      (set-box! ans-chars-box (fx+ ac (string-length pc))))))
                                (when (and (not in-think?)
                                           (or (fx< close-think-tok 0) (not (fx= tk close-think-tok))))
                                  (set! ans-emitted (fx+ ans-emitted 1))
                                  (when (or (not tok-piece-fn) (%str-has-nonws? pc))
                                    (set! ans-nonws-emitted (fx+ ans-nonws-emitted 1))
                                    (when (fx= ans-nonws-emitted 8)
                                      (pb-set-post-close! ws pc-bans))))
                                (when (and cgov (fx> (string-length pc) 0))
                                  (cac-obs-piece! cgov pc)))
                              (if (or (broken-fn) (stop-check-fn))
                                (begin
                                  (flush-wave!)
                                  (when stab
                                    (ds-adv-egress! stab (fx+ em 1)))
                                  (fls! ws)
                                  (log-decode-timing! (fx+ em 1) (fx+ waves 1))
                                  (vector (fx+ em 1) (fx+ waves 1) next-dp next-da
                                          (flmax 0.01 (fl- (%now-ms) t0))))
                                (scan (fx+ i 1) (fx+ em 1))))))))))))))))))))))
      (lambda ()
        ((.@ jl pb-attach-entropy-sync!) ws #f)
        ((.@ jl pb-attach-b1-prepare!) ws #f)))))
