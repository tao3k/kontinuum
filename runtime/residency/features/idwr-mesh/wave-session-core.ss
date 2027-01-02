;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Wave-session core helpers, MTP slot bridge, and open-span runner.

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :std/string/utf8 utf8->string)
        (only-in :clan/poo/object .@ .call object?)
        (only-in :tao3k/kontinuum/std/contracts/rate-distortion
                 RateDistortionContractMixin.)
        (only-in :tao3k/kontinuum/std/cjk/objects cjk-utf8-token-flags)
        (only-in :tao3k/kontinuum/profiles/inference/objects
                 model-profile-cjk-stability-enabled?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-gpu-working-set-cap-mib
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state? pre-wired-pool-state-cap-per-layer)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver?
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-set-live-entropy-mbits!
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
                 model-session-mtp-rewind! model-session-mtp-stash-b1-cooldown! model-session-mtp-stash-non-mtp-post-cooldown!)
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
        (only-in :tao3k/kontinuum/runtime/wavefront/entropy-certificate-sync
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

(export #t)

(declare (block) (standard-bindings) (extended-bindings))

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

;; Per-`prog` persistent `EpistemicWaveSession`, `StreamingAstDrafter`, & opt-in `stability-wavefront-bridge` caches.
(def +full-rt-wave-session-cache+ (make-concurrent-table 8 eq? eq?-hash))
(def +full-rt-streaming-ast-cache+ (make-concurrent-table 8 eq? eq?-hash))
(def +full-rt-stability-bridge-cache+ (make-concurrent-table 8 eq? eq?-hash))

(def (%full-rt-ensure-bpat-solver! prog)
  (and prog (active-idwr-bpat-wave-solver)))

;; Boot-invariant host UMA geometry `(vector total-ram-mib gpu-cap-mib os-floor-mib)` cached once per process
;; (`0.00 ms` per-turn overhead instead of spawning blocking `vm_stat`/`sysctl`/`memory_pressure` every turn).
(def +full-rt-host-uma-geom-box+ (make-atomic-box #f))

(def (%full-rt-capture-host-uma-geom)
  (let ((hit (atomic-box-ref +full-rt-host-uma-geom-box+ (memory-order acquire))))
    (if (vector? hit)
      hit
      (let* ((tel   (host-os-detailed-memory-telemetry))
             (tram  (fxmax 1024 (host-memory-telemetry-total-ram-mib tel)))
             (gcap  (host-memory-telemetry-gpu-working-set-cap-mib tel))
             (osflr (adaptive-os-floor-mib tram gcap))
             (v     (vector tram gcap osflr)))
        (atomic-box-set! +full-rt-host-uma-geom-box+ v (memory-order release))
        v))))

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
    (concurrent-table-delete! +full-rt-streaming-ast-cache+ prog)
    (full-rt-dflash-cache-delete! prog)
    (concurrent-table-delete! +full-rt-stability-bridge-cache+ prog)
    ((.@ (.@ FullRtWorkerFeatures. jacobi-lookahead) unregister-pruner!) prog))
  (void))

;; Zero-hole `blk.N` MTP KV sync across bounded-thinking forced `</think>` spans
;; (`base-pos' + 1 == main-pos'`), keeping Elastic-Surge MTP aligned into Answer phase!
(def (full-rt-wave-session-sync-mtp-forced-span-pre! prog rt (last-tok : :fixnum)) => :symbol
  (let ((ws (and prog rt (model-session-mtp-draft-fn rt)
                 (concurrent-table-ref +full-rt-wave-session-cache+ prog #f))))
    (if (or (not ws) (fx< last-tok 0))
      'none
      (let* ((jl  (.@ FullRtWorkerFeatures. jacobi-lookahead))
             (at? ((.@ jl pb-has-sub-ms-slot?) ws)))
        (if (not at?)
          'none
          (let ((cd? (and ((.@ jl pb-mtp-in-cooldown?) ws) #t)))
            (if (.call RateDistortionContractMixin. mtp-b1-presync-admissible? #t cd?)
              (begin (model-session-mtp-sync-b1-pre! rt last-tok) 'sync)
              (begin (model-session-mtp-stash-b1-cooldown! rt last-tok) 'stash))))))))

(def (full-rt-wave-session-sync-mtp-forced-span-post!
       rt (mode : :symbol) (close-toks : :list) (cl-n : :fixnum) (pos0 : :fixnum)) => :void
  (when (and rt (fx> cl-n 0) (not (eq? mode 'none)))
    (let ((mc (fx- cl-n 1)))
      (cond
        ((eq? mode 'sync)
         (if (fx> mc 0)
           (let ((min2 (make-s32vector mc 0)))
             (let lp ((xs close-toks) (j 0))
               (when (and (pair? xs) (fx< j mc))
                 (s32vector-set! min2 j (:- (car xs) :fixnum))
                 (lp (cdr xs) (fx+ j 1))))
             (model-session-mtp-prefill-chunk! rt min2 mc pos0 (fx- cl-n 1)))
           (model-session-mtp-prefill-chunk! rt '#s32() 0 pos0 0)))
        ((and (eq? mode 'stash) (fx> mc 0))
         (let ((min2 (make-s32vector mc 0)))
           (let lp ((xs close-toks) (j 0))
             (when (and (pair? xs) (fx< j mc))
               (s32vector-set! min2 j (:- (car xs) :fixnum))
               (lp (cdr xs) (fx+ j 1))))
           (model-session-mtp-stash-non-mtp-post-cooldown! rt min2 cl-n pos0))))))
  (void))

(def (%ast-prefix-sig (hist-ids : :list))
  (let lp ((xs hist-ids) (k 0) (acc '()))
    (if (or (null? xs) (fx>= k 8))
      (reverse acc)
      (lp (cdr xs) (fx+ k 1) (cons (car xs) acc)))))

;; Persistent per-`prog` `StreamingAstDrafter` with pure turn-boundary transition
;; (`PersistentAstAndGraftOnlyTraceJitLaw.lean` Section 2):
;; clears transient lexical state on every turn, preserves bounded learned symbols
;; across multi-turn continuations (matching prompt opening prefix), and fully resets
;; on fresh conversations.
(def (full-rt-wave-session-ensure-streaming-ast! prog (hist-ids : :list))
  (let* ((sir (.@ FullRtWorkerFeatures. structured-ir-core))
         (sig (%ast-prefix-sig hist-ids))
         (hit (and prog (concurrent-table-ref +full-rt-streaming-ast-cache+ prog #f))))
    (if (and (pair? hit) (car hit))
      (let ((ast-d (car hit))
            (old-sig (cdr hit)))
        (if (and (pair? sig) (pair? old-sig) (equal? sig old-sig))
          ((.@ sir streaming-ast-begin-turn!) ast-d)
          (begin
            ((.@ sir streaming-ast-reset!) ast-d)
            (when prog
              (concurrent-table-set! +full-rt-streaming-ast-cache+ prog (cons ast-d sig)))))
        ast-d)
      (let ((fresh ((.@ sir create-streaming-ast-drafter))))
        (when prog
          (concurrent-table-set! +full-rt-streaming-ast-cache+ prog (cons fresh sig)))
        fresh))))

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
          ((.@ jl pb-attach-trace-jit!) hit tjb-opt)
          ((.@ jl trace-jit-set-eos-ids!) tjb-opt eos-ids)
          (when rt-opt ((.@ jl trace-jit-set-cjk-flags-fn!) tjb-opt (%make-rt-cjk-tok-flags-fn rt-opt))))
        ;; Dynamic Elastic-Surge-Coupled MTP Slot Sync (`Law SRM-2`):
        ;; attaches live `blk.N` MTP slot the instant Surge lifts effective residency above
        ;; ROI floor (Turn 2+), and detaches cleanly on Surge contraction or OS pressure!
        (when rt-opt
          (let* ((has-df? (and (model-session-mtp-draft-fn rt-opt) #t))
                 (pdrv    (and prog (pre-wired-expert-slab-driver-for-prog prog)))
                 (over?   (and (pre-wired-expert-slab-driver? pdrv)
                               (not (pre-wired-expert-slab-driver-inram-strided? pdrv))))
                 (cur-at? ((.@ jl pb-has-sub-ms-slot?) hit))
                 (roi-ok? (and has-df? (epistemic-session-mtp-roi-admissible? prog)))
                 (tel     (host-os-detailed-memory-telemetry))
                 (prs     (host-memory-telemetry-kernel-pressure-level tel))
                 (swp     (host-memory-telemetry-swapout-pages-per-s tel))
                 (act     (ewm.srm-dynamic-mtp-slot-action has-df? over? cur-at? roi-ok? prs swp)))
            (cond
              ((fx= act 1)
               (let ((mtp (%make-live-mtp-slot rt-opt prog)))
                 (when mtp
                   ((.@ jl pb-sync-sub-ms-slot!)
                    hit mtp
                    (lambda (tk) (model-session-mtp-sync-b1-pre! rt-opt tk))
                    (lambda (tk) (model-session-mtp-stash-b1-cooldown! rt-opt tk))
                    (lambda (out-acc n-acc pos0)
                      (model-session-mtp-prefill-chunk! rt-opt out-acc (fx- n-acc 1) pos0 (fx- n-acc 1)))
                    (lambda (out-acc n-acc pos0)
                      (model-session-mtp-stash-non-mtp-post-cooldown! rt-opt out-acc n-acc pos0))))))
              ((fx= act 2)
               ((.@ jl pb-sync-sub-ms-slot!) hit #f #f #f #f #f)))))
        hit)
      (let* ((prn  ((.@ jl ensure-q6k-pruner!) prog))
             (mtp  (%make-live-mtp-slot rt-opt prog))
             (jdrv ((.@ jl create-device-driver) prog tenc max-j: 0 init-budget: 0 pruner-opt: prn sub-ms-slot: mtp))
             (_bp  (when (and rt-opt mtp)
                     ((.@ jl device-set-b1-presync-fn!) jdrv (lambda (tk) (model-session-mtp-sync-b1-pre! rt-opt tk)))
                     ((.@ jl device-set-b1-cooldown-stash-fn!) jdrv (lambda (tk) (model-session-mtp-stash-b1-cooldown! rt-opt tk)))
                     ((.@ jl device-set-non-mtp-postsync-fn!) jdrv
                       (lambda (out-acc n-acc pos0)
                         (model-session-mtp-prefill-chunk! rt-opt out-acc (fx- n-acc 1) pos0 (fx- n-acc 1))))
                     ((.@ jl device-set-non-mtp-post-cooldown-stash-fn!) jdrv
                       (lambda (out-acc n-acc pos0)
                         (model-session-mtp-stash-non-mtp-post-cooldown! rt-opt out-acc n-acc pos0)))))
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

;; Greedy Open-Span Speculative Runner:
;; returns a typed `OpenSpanRunnerIface` backed by the warm persistent `EpistemicWaveSession`
;; for BOTH pure-attention + DFlash AND recurrent GDN + native MTP.
(def (full-rt-wave-session-make-open-span-runner rt prog (temp : :flonum) (c4-opt #f))
  (let* ((temp-milli (inexact->exact (round (fl* (flmax 0.0 temp) 1000.0))))
         (has-rec?   (and (gpu-prog-has-recurrent? prog) #t))
         (has-df?    (and (full-rt-wave-session-dflash-active? prog) #t))
         (has-mtp?   (and rt (model-session-mtp-draft-fn rt)
                          (epistemic-session-mtp-roi-admissible? prog) #t)))
    (if (not (open-span-wave-runner-admissible? temp-milli has-df? has-rec? has-mtp?))
      #f
      (let* ((jl     (.@ FullRtWorkerFeatures. jacobi-lookahead))
             (sir    (.@ FullRtWorkerFeatures. structured-ir-core))
             (ast-d  ((.@ sir create-streaming-ast-drafter)))
             (ast-seed! (.@ sir streaming-ast-seed-prompt!))
             (ast-obs!  (.@ sir streaming-ast-observe-token!))
             (tok-piece-fn (%make-rt-tok-piece-str-fn rt))
             (sens   (and (c4-rewriter-stack? c4-opt)
                          (c4-rewriter-stack-active-logit-entropy-sensor c4-opt)))
             (pdrv   (pre-wired-expert-slab-driver-for-prog prog))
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
                   (mcd?  (.@ jl pb-mtp-in-cooldown?))
                   (egov  ((.@ jl pb-entropy-gov) ws))
                   (acc   (make-s32vector 64 0))
                   (inited? #f)
                   (last-w-pos0 0))
               (make-closure-open-span-runner-iface
                 ;; `init-prompt!`: eager turn-entry grounding BEFORE structural prefix overwrites `tap_mh_f16`.
                 ;; Resets stale preceding-turn entropy (`-1`) and seeds `StreamingAstDrafter` with prompt tokens!
                 (lambda ()
                   (let ((p0 (:- (gpu-prog-pos prog) :fixnum)))
                     (set! inited? #t)
                     (set! last-w-pos0 p0)
                     (when (pre-wired-expert-slab-driver? pdrv)
                       (pre-wired-expert-slab-driver-set-live-entropy-mbits! pdrv -1))
                     ((.@ jl pb-set-escape-directive!) ws '() 0 -1 14.0)
                     ((.@ jl pb-set-post-close-ban-toks!) ws '())
                     ((.@ jl pb-set-eos-exclude-toks!) ws (model-session-eos-ids rt))
                     ((.@ jl pb-set-in-think-eos-redirect!) ws -1)
                     ((.@ jl pb-attach-streaming-ast!) ws ast-d)
                     (agrm! ws #f #f #f)
                     (when df-ok? (sgov! df egov) (att! ws df))
                     (beg! ws)
                     (let ((pids (model-session-last-prompt-ids rt)))
                       (when (pair? pids)
                         (ast-seed! ast-d pids 256)
                         ((.@ jl pb-seed-tokens-async!) ws pids)
                         (when df-ok? ((.@ jl dflash-refresh-frspec!) df pids))))
                     (when df-ok? (rb! df p0) (sync! df))
                     0))
                 ;; `pre-delta!`: pre-delta `blk.N` MTP sync BEFORE prefix decode overwrites `main-b-h4`
                 ;; (during MTP cooldown, stashes `(h, tok)` in UMA with `0` GPU CBs via `SMH-4a`).
                 (lambda (first-tok)
                   (when (fx>= first-tok 0)
                     (let ((cd? (and (mcd? ws) #t)))
                       (cond
                         ((.call RateDistortionContractMixin. mtp-b1-presync-admissible? has-mtp? cd?)
                          (model-session-mtp-sync-b1-pre! rt first-tok))
                         ((and has-mtp? cd?)
                          (model-session-mtp-stash-b1-cooldown! rt first-tok)))))
                   0)
                 ;; `sync-mtp-delta!`: post-delta `blk.N` MTP chunk sync (`base-pos + 1 == main-pos`,
                 ;; stashing zero-CB UMA states during MTP cooldown via `SMH-4a`).
                 (lambda (pos0 toks)
                   (when (pair? toks)
                     (let* ((cd?   (and (mcd? ws) #t))
                            (del-n (length toks))
                            (mc    (fx- del-n 1)))
                       (cond
                         ((.call RateDistortionContractMixin. mtp-b1-presync-admissible? has-mtp? cd?)
                          (if (fx> mc 0)
                            (let ((min2 (make-s32vector mc 0)))
                              (let lp-m ((xs (cdr toks)) (j 0))
                                (when (and (pair? xs) (fx< j mc))
                                  (s32vector-set! min2 j (:- (car xs) :fixnum))
                                  (lp-m (cdr xs) (fx+ j 1))))
                              (model-session-mtp-prefill-chunk! rt min2 mc pos0 (fx- del-n 1)))
                            (model-session-mtp-prefill-chunk! rt '#s32() 0 pos0 0)))
                         ((and has-mtp? cd? (fx> mc 0))
                          (let ((min2 (make-s32vector mc 0)))
                            (let lp-m ((xs (cdr toks)) (j 0))
                              (when (and (pair? xs) (fx< j mc))
                                (s32vector-set! min2 j (:- (car xs) :fixnum))
                                (lp-m (cdr xs) (fx+ j 1))))
                            (model-session-mtp-stash-non-mtp-post-cooldown! rt min2 del-n pos0))))))
                   0)
                 ;; `sync-kv!`: eager per-pass incremental DFlash grounding.
                 (lambda () (when df-ok? (sync! df)) 0)
                 ;; `rewind-to!`: `0-ULP` open-span boundary rewind via `recurrent-open-span-rewind-action`.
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
                 ;; `run-span!`: speculative open-span wave loop.
                 ;; Recurrent GDN `pos0` snapshots are fused directly inside the wave/commit CB
                 ;; (`pb-set-save-snap-on-commit!`: `%emit-snap-rec!` when `ro-gdn?=#f`, or
                 ;; coalesced `live -> snap` blits inside `gpu-prog-commit-wave-1cb!` when `ro-gdn?=#t`),
                 ;; eliminating 100% of separate pre-wave `gpu-prog-recur-snapshot!` Metal CBs (`3 CB -> 2 CB`)!
                 (lambda (cur-tok max-n on-tok! flush-wave! stop?-fn warm-continue? on-extra-tok!-opt)
                   (let ((p0 (:- (gpu-prog-pos prog) :fixnum))
                         (set-snap! (.@ jl pb-set-save-snap-on-commit!)))
                     (when df-ok? (sgov! df egov) (att! ws df))
                     (agrm! ws #f #f #f)
                     (unless (or warm-continue? inited?) (beg! ws))
                     (when df-ok? (rb! df p0) (sync! df))
                     (dynamic-wind
                       (lambda () (when has-rec? (set-snap! ws #t)))
                       (lambda ()
                         (let lp ((cur cur-tok) (em 0) (wvs 0))
                           (if (or (fx>= em max-n) (stop?-fn))
                             (begin
                               (fls! ws)
                               (when df-ok? (rb! df (:- (gpu-prog-pos prog) :fixnum)))
                               wvs)
                             (let ((rem (fxmax 1 (fxmin 16 (fx- max-n em)))))
                               (set! last-w-pos0 (:- (gpu-prog-pos prog) :fixnum))
                               (let-values (((n-acc nanf _reg) (step! ws cur acc rem)))
                                 (when (and (fx> n-acc 0) (logit-entropy-sensor? sens))
                                   (let-values (((fresh? _mx sh _mm) (logit-entropy-sensor-poll-wave! sens n-acc)))
                                     (when fresh?
                                       (let ((hm (silicon-entropy-sanitize-mbits
                                                   (flfinite? sh)
                                                   (inexact->exact (round (fl* sh 1000.0))))))
                                         (when egov (entropy-governor-observe-silicon-entropy! egov sh))
                                         (when (pre-wired-expert-slab-driver? pdrv)
                                           (pre-wired-expert-slab-driver-set-live-entropy-mbits! pdrv hm))))))
                                 (if (or (fx<= n-acc 0) (fx> nanf 0))
                                   (begin
                                     (fls! ws)
                                     (when df-ok? (rb! df (:- (gpu-prog-pos prog) :fixnum)))
                                     (fx+ wvs 1))
                                   (begin
                                     (let feed ((i 0))
                                       (when (fx< i n-acc)
                                         (let ((tid (s32vector-ref acc i)))
                                           (if (stop?-fn)
                                             (when (procedure? on-extra-tok!-opt)
                                               (on-extra-tok!-opt tid))
                                             (begin
                                               (on-tok! tid)
                                               (when tok-piece-fn
                                                 (let ((pc (tok-piece-fn tid)))
                                                   (when (and (string? pc) (fx> (string-length pc) 0))
                                                     (ast-obs! ast-d tid pc)))))))
                                         (feed (fx+ i 1))))
                                     (flush-wave!)
                                     (if (stop?-fn)
                                       (begin
                                         (fls! ws)
                                         (when df-ok? (rb! df (:- (gpu-prog-pos prog) :fixnum)))
                                         (fx+ wvs 1))
                                       (lp (s32vector-ref acc (fx- n-acc 1)) (fx+ em n-acc) (fx+ wvs 1))))))))))
                       (lambda () (when has-rec? (set-snap! ws #f)))))))))))))
