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
                 resolve-model-profile
                 model-profile-cjk-stability-enabled?
                 model-profile-shortlist-ratios)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s host-storage-file-exists?)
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
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-config-and-taps
                 DFlashDrafterPolicy.)
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
                 current-epistemic-collapse-think-oopp-spec)
        (only-in "./runtime-module-graph.ss"
                 active-idwr-bpat-wave-solver
                 adaptive-os-floor-mib)
        (only-in "./turn-stability-stepper.ss"
                 build-turn-stability-dispatch
                 full-rt-step-decode-wave-stability!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
                 dflash-block-engine? dflash-block-engine-has-weights? dflash-block-engine-ctx-len
                 dflash-block-engine-pending-stash dflash-block-engine-max-ctx dflash-block-engine-block-size
                 dflash-block-engine-tap-max-rows dflash-block-engine-entropy-blocked
                 dflash-block-engine-governor-set!
                 dflash-engine-create dflash-engine-load-safetensors! dflash-engine-refresh-frspec!
                 dflash-engine-install-tap-hook! dflash-engine-ground-context!
                 dflash-engine-ground-context-rows! dflash-engine-on-prefill-chunk! dflash-engine-sync-prefill-context!
                 dflash-engine-reset! dflash-engine-clear-telemetry! dflash-engine-rollback-ctx!
                 dflash-engine-propose-tree!
                 dflash-engine-stats)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/shortlist
                 emmu-shortlist-build-ranked-core)
        (only-in :tao3k/kontinuum/runtime/inference-engine/bpe-tokenizer
                 tok-decode-piece-into-u8!)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 model-session-encode-text model-session-ranked-shortlist-core
                 model-session-vocab-size model-session-eos-ids
                 model-session-mtp-draft-fn model-session-mtp-advance!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos gpu-prog-max-seq gpu-prog-set-pos! gpu-prog-has-recurrent?)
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
        (only-in :tao3k/kontinuum/runtime/config/cli-bridge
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
  full-rt-wave-session-run-stream!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

;; Per-`prog` persistent `EpistemicWaveSession`, `DFlashBlockDrafter.`, & opt-in `stability-wavefront-bridge` caches.
(def +full-rt-wave-session-cache+ (make-concurrent-table 8 eq? eq?-hash))
(def +full-rt-dflash-cache+ (make-concurrent-table 8 eq? eq?-hash))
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
    (concurrent-table-delete! +full-rt-dflash-cache+ prog)
    (concurrent-table-delete! +full-rt-stability-bridge-cache+ prog)
    ((.@ (.@ FullRtWorkerFeatures. jacobi-lookahead) unregister-pruner!) prog))
  (void))

;; `DF-10`: Build byte-complete balanced bilingual `FR-Spec` shortlist (`256` single-byte
;; ASCII/punctuation including Gemma-4 `236700+` + `72%` ASCII/code + `25%` CJK + EOS)
;; once at DFlash load time via zero-alloc `tok-decode-piece-into-u8!` (`< 40 ms`).
(def (%build-dflash-ranked-shortlist rt-opt (kfr : :fixnum) (cjk-r : :real := 0.36) (asc-r : :real := 0.58))
  (if (or (not (vector? rt-opt)) (fx< (vector-length rt-opt) 7) (fx<= kfr 0))
    #f
    (let ((v   (:- (model-session-vocab-size rt-opt) :fixnum))
          (tok (vector-ref rt-opt 3))
          (cln (vector-ref rt-opt 6)))
      (if (or (fx<= v kfr) (not tok))
        #f
        (let ((raw-tmp (make-u8vector 256 0)))
          (emmu-shortlist-build-ranked-core
            v kfr
            (lambda (tid buf)
              (let ((rlen (tok-decode-piece-into-u8! tok tid raw-tmp)))
                (if (fx<= rlen 0)
                  0
                  (if (procedure? cln)
                    (let-values (((cb cl) (cln raw-tmp rlen)))
                      (let ((n (fxmin cl (u8vector-length buf))))
                        (when (fx> n 0) (subu8vector-move! cb 0 n buf 0))
                        n))
                    (let ((n (fxmin rlen (u8vector-length buf))))
                      (subu8vector-move! raw-tmp 0 n buf 0)
                      n)))))
            cjk-r asc-r (model-session-eos-ids rt-opt)))))))

(def (%make-rt-cjk-tok-flags-fn rt-opt)
  (and (vector? rt-opt) (fx>= (vector-length rt-opt) 7)
       (let ((tok (vector-ref rt-opt 3))
             (cln (vector-ref rt-opt 6))
             (raw (make-u8vector 64 0)))
         (and tok
              (lambda (tid)
                (let ((rlen (tok-decode-piece-into-u8! tok tid raw)))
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
             (raw (make-u8vector 128 0))
             (acc (make-u8vector 128 0))
             (alen 0))
         (and tok
              (lambda (tid)
                (let ((rlen (tok-decode-piece-into-u8! tok tid raw)))
                  (if (fx<= rlen 0)
                    ""
                    (let-values (((src slen)
                                  (if (procedure? cln)
                                    (cln raw rlen)
                                    (values raw rlen))))
                      (let ((n (fxmin slen (fx- 128 alen))))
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

(def (%resolve-profile-obj profile-id-opt)
  (cond
    ((object? profile-id-opt) profile-id-opt)
    ((symbol? profile-id-opt) (resolve-model-profile profile-id-opt))
    ((and (string? profile-id-opt) (fx> (string-length profile-id-opt) 0))
     (resolve-model-profile (string->symbol profile-id-opt)))
    (else #f)))

;; Load & attach declarative `DFlashBlockDrafter.` checkpoint once per `prog` and install tap hook on `tenc`.
;; SB-16/34: Always wire byte-complete multilingual ranked shortlist (`32768` CJK+code+256 bytes)
;; parameterized by `Profiles.Inference` shortlist ratios via shared `Std.Cjk`.
(def (full-rt-wave-session-ensure-dflash! prog tenc dflash-path-opt (rt-opt #f) (profile-id-opt #f))
  (let ((jl  (.@ FullRtWorkerFeatures. jacobi-lookahead))
        (cur (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (cond
      ((dflash-block-engine? cur)
       (let ((ws (concurrent-table-ref +full-rt-wave-session-cache+ prog #f)))
         (when ws
           (dflash-block-engine-governor-set! cur ((.@ jl pb-entropy-gov) ws))
           ((.@ jl pb-attach-dflash!) ws cur)))
       cur)
      ((eq? cur 'unavailable) #f)
      ((not (and prog (string? dflash-path-opt) (host-storage-file-exists? dflash-path-opt))) #f)
      (else
       (let* ((pol    DFlashDrafterPolicy.)
              (df-sp  (current-epistemic-collapse-think-oopp-spec))
              (df-blk (fxmax 4 (:- (.@ df-sp dflash-block-size) :fixnum)))
              (df-kfr (fxmax (:- (.@ pol default-frspec-k) :fixnum)
                             (:- (.@ df-sp dflash-frspec-k) :fixnum)))
              (fv?    (:- (.@ df-sp dflash-use-full-vocab-amx) :boolean))
              (ratios (model-profile-shortlist-ratios (%resolve-profile-obj profile-id-opt)))
              (df-ids (and rt-opt (not fv?)
                           (or (model-session-ranked-shortlist-core rt-opt df-kfr (car ratios) (cdr ratios))
                               (%build-dflash-ranked-shortlist rt-opt df-kfr (car ratios) (cdr ratios)))))
              (ws     (concurrent-table-ref +full-rt-wave-session-cache+ prog #f))
              (egov   (and ws ((.@ jl pb-entropy-gov) ws)))
              (df     (dflash-engine-create prog
                        governor: egov
                        block-size: df-blk
                        max-ctx: (:- (.@ pol default-max-ctx) :fixnum)
                        max-frspec-k: df-kfr
                        frspec-ids-opt: df-ids)))
         (if (and (dflash-block-engine? df)
                  (dflash-engine-load-safetensors! df dflash-path-opt shortlist-u32: df-ids))
           (begin
             (when tenc (dflash-engine-install-tap-hook! df tenc))
             (concurrent-table-set! +full-rt-dflash-cache+ prog df)
             (when ws ((.@ jl pb-attach-dflash!) ws df))
             df)
           (begin
             (concurrent-table-set! +full-rt-dflash-cache+ prog 'unavailable)
             #f)))))))

;; Per-chunk OOPP/flat prefill hook grounding aligned trailing prompt chunks into DFlash KV.
(def (full-rt-wave-session-dflash-post-chunk-hook prog)
  (let ((df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (and (dflash-block-engine? df) (dflash-block-engine-has-weights? df)
         (lambda (_p c0 cb tot)
           (dflash-engine-on-prefill-chunk! df c0 cb tot)
           (void)))))

;; Trailing prompt window (`max-ctx - block-size`) required by DFlash post-chunk grounding
;; (`ooppPostChunkSyncRequired`); early bulk chunks strictly outside this window keep full
;; `N=2` async double-buffered GPU/CPU overlap.
(def (full-rt-wave-session-dflash-post-chunk-window prog) => :fixnum
  (let ((df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (if (and (dflash-block-engine? df) (dflash-block-engine-has-weights? df))
      (fxmax 64 (fx- (dflash-block-engine-max-ctx df) (dflash-block-engine-block-size df)))
      0)))

;; SB-16 + dyadic prefill coherence: Ground any remaining prefill tail rows into DFlash KV
;; immediately after prefill (`pre-submit-hook` already streamed earlier dyadic chunks and
;; rewound on `pos0 < base + ctx`), restoring `base-pos + ctx-len == kvPos`.
(def (full-rt-wave-session-sync-dflash-prefill! prog (saved-toks : :fixnum := 0)) => :void
  (let ((df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (when (and (dflash-block-engine? df) (dflash-block-engine-has-weights? df))
      (let ((pos (:- (gpu-prog-pos prog) :fixnum)))
        (when (fx= pos 0)
          (dflash-engine-reset! df))
        (when (and (fx> saved-toks 0) (fx= pos saved-toks))
          (dflash-engine-rollback-ctx! df saved-toks))
        (when (fx> pos 0)
          (dflash-engine-sync-prefill-context! df)))))
  (void))

(def (full-rt-wave-session-dflash-stats prog)
  (let ((df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (and (dflash-block-engine? df) (dflash-engine-stats df))))

(def (full-rt-wave-session-dflash-active? prog) => :boolean
  (let ((df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (and (dflash-block-engine? df) (dflash-block-engine-has-weights? df) #t)))

;; Zero-cold-start DFlash diffusion warm-prime (`dflashWarmPrimeClosed` in Section 11):
;; runs 1 throwaway `dflash-engine-propose-tree!` pass during `/v1/models/warm` so all Metal
;; diffusion PSOs & cached diffusion tapes are hot before Turn-1 Wave-1 (eliminating `99.95 ms` spike).
(def (full-rt-wave-session-warm-prime-dflash! prog (anchor-tok : :fixnum := 4)) => :void
  (let ((df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (when (and (dflash-block-engine? df) (dflash-block-engine-has-weights? df))
      (let ((ot (make-s32vector 16 0))
            (op (make-s32vector 16 0)))
        (dflash-engine-propose-tree! df anchor-tok ot op (dflash-block-engine-block-size df) #t #t))))
  (void))

;; Full post-warm DFlash reset (`dflashWarmPrimeClosed` in Section 11): clears coordinates,
;; `tap-rows-min/max/last`, `emp-p-ewma`, and telemetry counters while preserving calibrated `tau(B)`.
(def (full-rt-wave-session-reset-dflash! prog) => :void
  (let ((df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (when (dflash-block-engine? df)
      (dflash-engine-reset! df)
      (dflash-engine-clear-telemetry! df)))
  (void))

(def (full-rt-wave-session-rollback-dflash! prog (target-pos : :fixnum)) => :void
  (let ((df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (when (dflash-block-engine? df)
      (dflash-engine-rollback-ctx! df target-pos)))
  (void))

(def (full-rt-wave-session-reset-dflash-telemetry! prog) => :void
  (let ((df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (when (dflash-block-engine? df)
      (dflash-engine-clear-telemetry! df)))
  (void))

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
             (jdrv ((.@ jl create-device-driver)
                    prog tenc max-j: 0 init-budget: 0 pruner-opt: prn sub-ms-slot: mtp))
             (ecb  ((.@ jl create-context-bridge) prog pruner-opt: prn))
             (ws   ((.@ jl create-epistemic-session)
                    jdrv trace-jit-opt: tjb-opt epistemic-ctx-opt: ecb)))
        (when ((.@ jl trace-jit?) tjb-opt)
          ((.@ jl trace-jit-set-eos-ids!) tjb-opt eos-ids)
          (when rt-opt ((.@ jl trace-jit-set-cjk-flags-fn!) tjb-opt (%make-rt-cjk-tok-flags-fn rt-opt))))
        (let ((df (concurrent-table-ref +full-rt-dflash-cache+ prog #f)))
          (when (dflash-block-engine? df)
            ;; `DF-8a`: Always bind DFlash to `ws`'s live `entropy-tree-governor` (never an orphan 16.7ms default!).
            (dflash-block-engine-governor-set! df ((.@ jl pb-entropy-gov) ws))
            ((.@ jl pb-attach-dflash!) ws df)))
        (concurrent-table-set! +full-rt-wave-session-cache+ prog ws)
        ws))))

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
         (prof (%resolve-profile-obj profile-id-opt))
         (cjk? (or (not prof) (model-profile-cjk-stability-enabled? prof))))
    ((.@ cjk create-observer)
     policy: pol
     tok-flags-fn: (and cjk? (%make-rt-cjk-tok-flags-fn rt-opt)))))

(def (%seed-context-bridge-turn! ws rt-opt tg-opt em-st-opt (hist-ids '()) (seed-fn #f)) => :void
  (let* ((jl  (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (ecb ((.@ jl pb-epistemic-ctx) ws)))
    (when ((.@ jl context-bridge?) ecb)
      ((.@ jl context-bridge-begin-turn!) ecb)
      ;; Propagate model-blind `</think>` close delimiter from `think-oopp` into fact-skeleton drafter.
      (when tg-opt
        (let ((ctoks ((.@ (.@ FullRtWorkerFeatures. think-oopp) close-toks) tg-opt)))
          (when (pair? ctoks)
            ((.@ jl context-bridge-set-thought-delimiters!) ecb -1 (:- (car ctoks) :fixnum)))))
      ;; Zero-re-encode grounding (`ics_utf8_cap_skip_sound`): feed already-tokenized `hist-ids`
      ;; directly into `EpistemicContextDrafter` + `ExactBitplaneLmHeadPruner` (eliminates
      ;; `53-71 ms` duplicate `model-session-encode-text` on live TTFT!).
      (when (pair? hist-ids)
        ((.@ jl context-bridge-seed-prompt!) ecb hist-ids clear-prev?: #f))
      ;; Seed bounded ICS salient archive snippets (`<= 3` snippets, `<= 2048` chars total) into
      ;; `FactSkeletonDrafter` (`active-facts > 0`) & pre-tail `SuffixWindowTreeDrafter` so
      ;; verbatim symbols archived by ICS draft at `0.00 ms` observer cost!
      (when (and rt-opt em-st-opt)
        (let* ((icf    (.@ FullRtWorkerFeatures. idwr-context-folding))
               (asnips ((.@ icf salient-archive-texts) em-st-opt))
               (snips  (if (pair? asnips) asnips
                         (let ((ft ((.@ icf focal-texts) em-st-opt)))
                           (if (and (pair? ft) (string? (car ft)))
                             (let* ((s (:- (car ft) :string))
                                    (n (string-length s)))
                               (if (fx>= n 24)
                                 (list (if (fx> n 2048) (substring s 0 2048) s))
                                 '()))
                             '())))))
          (when (pair? snips)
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
           (prof (%resolve-profile-obj profile-id-opt))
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
       (cb-opt #f))
  (let* ((jl    (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (ws    (full-rt-wave-session-ensure! prog tenc tjb-opt eos-ids rt-opt))
         (df    (full-rt-wave-session-ensure-dflash! prog tenc dflash-path-opt rt-opt profile-id-opt))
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
         (poll-rows-fn (.@ jl greedy-sensor-poll-rows))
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
         (_reg-pe0 (when cgov (%ensure-causal-policy-envelope-registered!)))
         (tok-piece-fn (and cgov (%make-rt-tok-piece-str-fn rt-opt)))
         (pc-bans   (if tg-opt ((.@ (.@ FullRtWorkerFeatures. think-oopp) post-close-ban-toks) tg-opt) '()))
         (forced-closed?    #f)
         (ans-emitted       0)
         (ans-nonws-emitted 0)
         (esc-used  0)
         (acc   (make-s32vector 64 0))
         (t0    (%now-ms))
         (b1-cnt 0) (b1-ms 0.0) (eb-cnt 0) (eb-ms 0.0) (sp-cnt 0) (sp-ms 0.0)
         (stab-ms 0.0) (emit-ms 0.0) (poll-ms 0.0)
         (log-decode-timing!
           (lambda (em wv)
             (let ((tot (flmax 0.01 (fl- (%now-ms) t0)))
                   (ep  (current-error-port)))
               (display
                 (string-append
                   "[decode-timing] em=" (number->string em)
                   " waves=" (number->string wv)
                   " tot=" (number->string (inexact->exact (round tot))) "ms"
                   " b1=" (number->string b1-cnt) "/" (number->string (inexact->exact (round b1-ms))) "ms"
                   " eblk=" (number->string eb-cnt) "/" (number->string (inexact->exact (round eb-ms))) "ms"
                   " spec=" (number->string sp-cnt) "/" (number->string (inexact->exact (round sp-ms))) "ms"
                   " stab=" (number->string (inexact->exact (round stab-ms))) "ms"
                   " emit=" (number->string (inexact->exact (round emit-ms))) "ms"
                   " poll=" (number->string (inexact->exact (round poll-ms))) "ms\n")
                 ep)
               (force-output ep)))))
    ((.@ jl pb-set-escape-directive!) ws '() 0 -1 14.0)
    ((.@ jl pb-set-post-close-ban-toks!) ws (if in-think? '() pc-bans))
    ((.@ jl pb-set-eos-exclude-toks!) ws eos-ids)
    ((.@ jl pb-set-in-think-eos-redirect!) ws (if in-think? close-think-tok -1))
    (beg! ws)
    (%seed-context-bridge-turn! ws rt-opt tg-opt em-st-opt hist-ids seed!)
    (when (pair? hist-ids) (seed! ws hist-ids))
    (when (and (dflash-block-engine? df) (dflash-block-engine-has-weights? df))
      (dflash-block-engine-governor-set! df ((.@ jl pb-entropy-gov) ws))
      ((.@ jl pb-attach-dflash!) ws df)
      (dflash-engine-rollback-ctx! df (:- (gpu-prog-pos prog) :fixnum))
      (when (pair? hist-ids) (dflash-engine-refresh-frspec! df hist-ids))
      ;; Ground any remaining prompt tail (`min(gap, last-tap-rows)`) in ONE CB.
      (dflash-engine-sync-prefill-context! df))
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
            (log-decode-timing! emitted waves)
            (vector emitted waves d-prop d-acc (flmax 0.01 (fl- (%now-ms) t0))))
          (let ((rem (fxmax 1 (fxmin 32 (fx- max-tokens emitted)))))
            (when (and s32b (fx>= pos 1024)
                       (super32-layer-bank-has-admissible-layer? (:- s32b super32-layer-bank) pos))
              (super32-layer-bank-prepare-wave! (:- s32b super32-layer-bank) pos 1 tenc: tenc))
            (when bslv (bf-enter! bslv))
            (let ((tw0 (%now-ms))
                  (eb0 (if (dflash-block-engine? df) (dflash-block-engine-entropy-blocked df) 0)))
            (let-values (((n-acc nanf _reg) (step! ws cur acc rem)))
              (let ((tw1 (%now-ms))
                    (eb1 (if (dflash-block-engine? df) (dflash-block-engine-entropy-blocked df) 0)))
                (let ((dms (flmax 0.0 (fl- tw1 tw0))))
                  (cond
                    ((and (eq? _reg 'direct-b1) (fx> eb1 eb0))
                     (set! eb-cnt (fx+ eb-cnt 1)) (set! eb-ms (fl+ eb-ms dms)))
                    ((eq? _reg 'direct-b1)
                     (set! b1-cnt (fx+ b1-cnt 1)) (set! b1-ms (fl+ b1-ms dms)))
                    (else
                     (set! sp-cnt (fx+ sp-cnt 1)) (set! sp-ms (fl+ sp-ms dms)))))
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
                              ;; Closed-loop committed-span `LogitEntropySensor.` -> `EntropyCertificateBridge.`
                              ;; polling AFTER `scan` updates `span-tr` (0-wave code-fence guard already armed!).
                              ;; Polls strictly `eff-n <= n-acc` committed rows (never rejected/vetoed rows).
                              (when (and (logit-entropy-sensor? sens) (or cb egov))
                                (let-values (((fresh? _mx sh mm)
                                              (logit-entropy-sensor-poll-wave!
                                                sens (poll-rows-fn eff-n n-acc))))
                                  (if fresh?
                                    (let ((hm (silicon-entropy-sanitize-mbits (flfinite? sh) (inexact->exact (round (fl* sh 1000.0)))))
                                          (mg (if (and (flfinite? mm) (fl>= mm 0.0)) (inexact->exact (round (fl* mm 1000.0))) 0)))
                                      (when egov (entropy-governor-observe-silicon-entropy! egov sh))
                                      (when cb (entropy-certificate-bridge-observe-wave! cb #t hm mg)))
                                    (when cb (entropy-certificate-bridge-observe-wave! cb #f 0 0)))))
                              (set! poll-ms (fl+ poll-ms (flmax 0.0 (fl- (%now-ms) tp0)))))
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
