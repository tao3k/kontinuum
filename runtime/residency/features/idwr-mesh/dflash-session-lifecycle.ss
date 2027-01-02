;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/dflash-session-lifecycle
;;;
;;; Decoupled Per-Program DFlash Checkpoint Lifecycle, Multilingual FR-Spec
;;; Shortlist Builder, & Prefill/Warmup Synchronization for `idwr-mesh`.
;;;
;;; Composes strictly through canonical `FullRtWorkerFeatures. jacobi-lookahead`
;;; (ZERO flat `dflash-block-drafter` or `dflash-config-and-taps` imports!).

(import :std/sync/concurrent
        (only-in :clan/poo/object .@ object?)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 ws-async-handle? default-ws-pool-submit-async! ws-pool-await-async!)
        (only-in :tao3k/kontinuum/profiles/inference/objects
                 resolve-model-profile
                 model-profile-shortlist-ratios)
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
                 current-epistemic-collapse-think-oopp-spec)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-file-exists?)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/shortlist
                 emmu-shortlist-build-ranked-core)
        (only-in :tao3k/kontinuum/runtime/inference-engine/bpe-tokenizer
                 tok-decode-piece-into-u8!)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 model-session-ranked-shortlist-core
                 model-session-vocab-size
                 model-session-eos-ids)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos gpu-prog-op-count
                 gpu-program-stage-slot gpu-prog-set-stage-slot!
                 gpu-program-last-plan-linear?
                 gpu-program-last-plan-linear?-set!)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 graph-tape-encoder? graph-tape-set-shortlist! graph-tape-set-shortlist-q6kgpu! graph-tape-clear-shortlist!
                 graph-tape-set-rewriter-subtag!
                 graph-tape-compile-or-patch-range!
                 graph-tape-encoder-pre-submit-hook graph-tape-run-pre-submit!
                 graph-tape-encoder-cache-hits graph-tape-encoder-cache-hits-set!
                 graph-tape-encoder-cache-misses graph-tape-encoder-cache-misses-set!)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver? pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-surge-coal-ready?
                 pre-wired-expert-slab-driver-layers
                 pre-wired-slab-layer-merge-lo
                 pre-wired-expert-slab-driver-prewarm-inram-ind-cache!
                 pre-wired-expert-slab-driver-refresh-hot-swizzle!)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 oopp-prefill-enabled?)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? c4-rewriter-stack-active-certified-super32)
        (only-in :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
                 certified-super32-bank?)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 shortlist-prewarm-mode-tag-required?
                 inram-shortlist-prewarm-positions)
        "./full-rt-feature-assembly.ss")

(export
  full-rt-resolve-profile-obj
  full-rt-dflash-cache-ref
  full-rt-dflash-cache-delete!
  full-rt-wave-session-prestage-dflash-shortlist-async!
  full-rt-wave-session-ensure-dflash!
  full-rt-wave-session-dflash-post-chunk-hook
  full-rt-wave-session-dflash-post-chunk-window
  full-rt-wave-session-sync-dflash-prefill!
  full-rt-wave-session-sync-dflash-forced-span!
  full-rt-wave-session-dflash-stats
  full-rt-wave-session-dflash-active?
  full-rt-wave-session-warm-prime-dflash!
  full-rt-wave-session-reset-dflash!
  full-rt-wave-session-rollback-dflash!
  full-rt-wave-session-reset-dflash-telemetry!)

(declare (block) (standard-bindings) (extended-bindings))

(def +full-rt-dflash-cache+ (make-concurrent-table 8 eq? eq?-hash))
(def +full-rt-dflash-shortlist-futures+ (make-concurrent-table 8 eq? eq?-hash))

(def (full-rt-dflash-cache-ref prog)
  (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f)))

(def (full-rt-dflash-cache-delete! prog) => :void
  (when prog
    (concurrent-table-delete! +full-rt-dflash-cache+ prog)
    (concurrent-table-delete! +full-rt-dflash-shortlist-futures+ prog))
  (void))

;; `ST-5` (`warmShortlistOverlapSafe`): Pure CPU-only (`0` GPU ops, `max_concurrent_device == 1`)
;; Actor pre-staging of the `O(V)` ranked bilingual FR-Spec shortlist concurrently with
;; `` (`tapes`) & `` (`prime`), hiding ~400-600ms of warm latency!
(def (full-rt-wave-session-prestage-dflash-shortlist-async! prog rt-opt (profile-id-opt #f)) => :boolean
  (if (or (not prog) (not rt-opt)
          (concurrent-table-ref +full-rt-dflash-cache+ prog #f)
          (concurrent-table-ref +full-rt-dflash-shortlist-futures+ prog #f))
    #f
    (let* ((jl     (.@ FullRtWorkerFeatures. jacobi-lookahead))
           (pol    (.@ jl dflash-policy))
           (df-sp  (current-epistemic-collapse-think-oopp-spec))
           (fv?    (:- (.@ df-sp dflash-use-full-vocab-amx) :boolean))
           (df-kfr (let ((ck (:- (.@ df-sp dflash-frspec-k) :fixnum)))
                     (if (fx> ck 0) ck (:- (.@ pol default-frspec-k) :fixnum)))))
      (if (or fv? (fx<= df-kfr 0))
        #f
        (let* ((ratios  (model-profile-shortlist-ratios (full-rt-resolve-profile-obj profile-id-opt)))
               (cjk-r   (car ratios))
               (asc-r   (cdr ratios))
               (res-box (make-vector 1 #f))
               (h       (default-ws-pool-submit-async! 1 1
                          (lambda (_wid _sbuf _lo _hi)
                            (vector-set! res-box 0
                              (or (model-session-ranked-shortlist-core rt-opt df-kfr cjk-r asc-r)
                                  (%build-dflash-ranked-shortlist rt-opt df-kfr cjk-r asc-r))))
                          1)))
          (concurrent-table-set! +full-rt-dflash-shortlist-futures+ prog (vector df-kfr h res-box))
          #t)))))

(def (full-rt-resolve-profile-obj profile-id-opt)
  (cond
    ((object? profile-id-opt) profile-id-opt)
    ((symbol? profile-id-opt) (resolve-model-profile profile-id-opt))
    ((and (string? profile-id-opt) (fx> (string-length profile-id-opt) 0))
     (resolve-model-profile (string->symbol profile-id-opt)))
    (else #f)))

;; Build byte-complete balanced bilingual `FR-Spec` shortlist (`256` single-byte
;; ASCII/punctuation + ASCII/code + CJK + EOS) once at DFlash load time.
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
              (let ((rlen (fxmin (tok-decode-piece-into-u8! tok tid raw-tmp) (u8vector-length raw-tmp))))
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

;; Load & attach declarative `DFlashBlockDrafter.` checkpoint once per `prog` and install tap hook on `tenc`.
(def (full-rt-wave-session-ensure-dflash!
       prog tenc dflash-path-opt (rt-opt #f) (profile-id-opt #f) (ws-opt #f)
       should-yield?: (should-yield?-fn #f)
       c4-opt: (c4-opt #f))
  (let* ((jl   (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (df?  (.@ jl dflash-engine?))
         (cur  (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (cond
      ((df? cur)
       (when ws-opt
         ((.@ jl dflash-set-governor!) cur ((.@ jl pb-entropy-gov) ws-opt))
         ((.@ jl pb-attach-dflash!) ws-opt cur))
       cur)
      ((eq? cur 'unavailable) #f)
      ((not (and prog (string? dflash-path-opt) (host-storage-file-exists? dflash-path-opt))) #f)
      (else
       (let* ((pol    (.@ jl dflash-policy))
              (df-sp  (current-epistemic-collapse-think-oopp-spec))
              (df-blk (fxmax 4 (:- (.@ df-sp dflash-block-size) :fixnum)))
              (df-kfr (let ((ck (:- (.@ df-sp dflash-frspec-k) :fixnum)))
                        (if (fx> ck 0) ck (:- (.@ pol default-frspec-k) :fixnum))))
              (fv?    (:- (.@ df-sp dflash-use-full-vocab-amx) :boolean))
              (ratios (model-profile-shortlist-ratios (full-rt-resolve-profile-obj profile-id-opt)))
              (fut    (concurrent-table-ref +full-rt-dflash-shortlist-futures+ prog #f))
              (_clrf  (when fut (concurrent-table-delete! +full-rt-dflash-shortlist-futures+ prog)))
              (df-ids (and rt-opt (not fv?)
                           (or (and (vector? fut) (fx= (:- (vector-ref fut 0) :fixnum) df-kfr)
                                    (ws-async-handle? (vector-ref fut 1))
                                    (begin (ws-pool-await-async! (vector-ref fut 1))
                                           (vector-ref (vector-ref fut 2) 0)))
                               (model-session-ranked-shortlist-core rt-opt df-kfr (car ratios) (cdr ratios))
                               (%build-dflash-ranked-shortlist rt-opt df-kfr (car ratios) (cdr ratios)))))
              (egov   (and ws-opt ((.@ jl pb-entropy-gov) ws-opt)))
              (df     ((.@ jl dflash-create) prog
                        governor: egov
                        block-size: df-blk
                        max-ctx: (:- (.@ pol default-max-ctx) :fixnum)
                        max-frspec-k: df-kfr
                        frspec-ids-opt: df-ids)))
         (if (and (df? df)
                  ((.@ jl dflash-load-safetensors!) df dflash-path-opt shortlist-u32: df-ids))
           (begin
             (when tenc ((.@ jl dflash-install-tap-hook!) df tenc))
             ;; Register & attach BEFORE optional shortlist tape prewarm
             ;; (`MultiturnQuiescentKvExcisionAndAsyncLifecycleLaw.lean` Section 3)
             ;; so optional prewarm faults or live-turn preemption never orphan or reload `df`.
             (concurrent-table-set! +full-rt-dflash-cache+ prog df)
             (when ws-opt ((.@ jl pb-attach-dflash!) ws-opt df))
             (let ((yielded? (lambda () (and (procedure? should-yield?-fn) (should-yield?-fn)))))
               (when (and (not (yielded?)) (graph-tape-encoder? tenc) rt-opt)
                 (let* ((pdrv  (pre-wired-expert-slab-driver-for-prog prog))
                        (ir?   (and (pre-wired-expert-slab-driver? pdrv)
                                    (pre-wired-expert-slab-driver-inram-strided? pdrv)
                                    #t))
                        (sg-c? (and (pre-wired-expert-slab-driver? pdrv)
                                    (pre-wired-expert-slab-driver-surge-coal-ready? pdrv)
                                    #t))
                        (bg-warm? (procedure? should-yield?-fn))
                        (slbid (:- ((.@ jl dflash-frspec-ids-bid) df) :fixnum))
                        (kfr   (:- ((.@ jl dflash-k-fr) df) :fixnum))
                        (vsz   (:- (model-session-vocab-size rt-opt) :fixnum))
                        (tel-s (host-os-detailed-memory-telemetry))
                        (prs-s (host-memory-telemetry-kernel-pressure-level tel-s))
                        (swp-s (host-memory-telemetry-swapout-pages-per-s tel-s)))
                   (when (ewm.ttp-lumi-shortlist-prewarm-admissible?
                           ir? sg-c? (yielded?) (fx>= slbid 0) kfr vsz prs-s swp-s)
                     (with-catch
                       (lambda (_e) (void))
                       (lambda ()
                         ;; Prewarm shortlist tapes across In-RAM (`prewarm-inram-ind-cache!`) AND
                         ;; LUMI Surge (`FR-Spec 88K` tail compile, `TTP-4b`).
                         (let* ((saved-hits   (:- (graph-tape-encoder-cache-hits tenc) :fixnum))
                                (saved-misses (:- (graph-tape-encoder-cache-misses tenc) :fixnum))
                                (saved-lin?   (and (gpu-program-last-plan-linear? prog) #t))
                                (cs32-raw     (and (c4-rewriter-stack? c4-opt)
                                                   (c4-rewriter-stack-active-certified-super32 c4-opt)))
                                (cs32         (and (certified-super32-bank? cs32-raw) cs32-raw))
                                (with-mode!   (.@ (.@ FullRtWorkerFeatures. idwr-tape-prewarm) with-prewarm-mode!))
                                (sl-widths    (cond ((and ir? bg-warm?)
                                                     ((.@ (.@ FullRtWorkerFeatures. silence-warm) shortlist-prewarm-widths)))
                                                    (ir? '(1 2 4 8 16))
                                                    (else '(1 2 4 8))))
                                (sl-pos       (cond ((and ir? bg-warm?)
                                                     (inram-shortlist-prewarm-positions (and cs32 #t)))
                                                    (ir? '(0 256))
                                                    (else '(0))))
                                (q6-bid       (:- ((.@ jl dflash-fr-q6kgpu-bid) df) :fixnum))
                                (q6-len       (:- ((.@ jl dflash-fr-q6kgpu-len) df) :fixnum))
                                (old-slot     (:- (gpu-program-stage-slot prog) :fixnum))
                                (lays-p       (and (not ir?) (pre-wired-expert-slab-driver-layers pdrv)))
                                (tail-lo      (if (and (vector? lays-p) (fx> (vector-length lays-p) 0))
                                                (pre-wired-slab-layer-merge-lo
                                                  (vector-ref lays-p (fx- (vector-length lays-p) 1)))
                                                0))
                                (warm-pass!
                                  (lambda ()
                                    (for-each
                                      (lambda (pos-h)
                                        (unless (yielded?)
                                          (for-each
                                            (lambda (bw)
                                              (unless (yielded?)
                                                (for-each
                                                  (lambda (lin?)
                                                    (unless (yielded?)
                                                      (let ((body (lambda ()
                                                                    (set! (gpu-program-last-plan-linear? prog) lin?)
                                                                    (if ir?
                                                                      (pre-wired-expert-slab-driver-prewarm-inram-ind-cache!
                                                                        pdrv tenc (list bw) (list pos-h))
                                                                      (graph-tape-compile-or-patch-range!
                                                                        tenc tail-lo (:- (gpu-prog-op-count prog) :fixnum) bw pos-h #t 0)))))
                                                        (if (and cs32 (procedure? with-mode!)
                                                                 (or (shortlist-prewarm-mode-tag-required? #t pos-h) #t))
                                                          (with-mode! cs32 tenc #t lin? bw pos-h body)
                                                          (let ((nops (:- (gpu-prog-op-count prog) :fixnum)))
                                                            (dynamic-wind
                                                              (lambda () (graph-tape-run-pre-submit! tenc 0 nops bw pos-h #t 0))
                                                              body
                                                              (lambda () (graph-tape-run-pre-submit! tenc 0 nops 1 0 #t 0))))))))
                                                  (if ((.@ (.@ FullRtWorkerFeatures. silence-warm) linear-plan-prewarm-admissible?) bw)
                                                    '(#f #t)
                                                    '(#f)))))
                                            sl-widths)))
                                      sl-pos))))
                           (dynamic-wind
                             (lambda ()
                               (if (and (fx>= q6-bid 0) (fx>= q6-len kfr))
                                 (graph-tape-set-shortlist-q6kgpu! tenc slbid kfr q6-bid q6-len)
                                 (graph-tape-set-shortlist! tenc slbid kfr)))
                             (lambda ()
                               ;; Dual-slot (`stage-slot 0` AND `stage-slot 1`) prewarm parity:
                               ;; 3-stage pipeline alternates `0 <-> 1` every wave, so warming both
                               ;; slots eliminates `31`-subrange mid-turn cold compile cascades.
                               (gpu-prog-set-stage-slot! prog 0)
                               (warm-pass!)
                               (when (and ir? (not (yielded?)))
                                 (gpu-prog-set-stage-slot! prog 1)
                                 (warm-pass!))
                               ;; Complete `BoundedKl` (`fp16-amx = #t`) shortlist prewarm across `(8 16)`
                               ;; x `pos in (0 256)` x `stage-slot in (0 1)` for `Q6_K_GPU` prefixes
                               ;; (or `Q4_0_GPU` / indirect `Q6_K` fallback), eliminating Turn-1 `BKL` cold misses!
                               (let ((q4-bid (:- ((.@ jl dflash-fr-q4gpu-bid) df) :fixnum))
                                     (kdrf   (:- ((.@ jl dflash-k-fr-draft) df) :fixnum))
                                     (warm-bkl-fp16!
                                       (lambda (set-sl-fn!)
                                         (dynamic-wind
                                           (lambda ()
                                             (set-sl-fn!)
                                             (graph-tape-set-rewriter-subtag! tenc 'fp16-amx #t))
                                           (lambda ()
                                             (for-each
                                               (lambda (sl)
                                                 (unless (yielded?)
                                                   (gpu-prog-set-stage-slot! prog sl)
                                                   (for-each
                                                     (lambda (pos-h)
                                                       (unless (yielded?)
                                                         (for-each
                                                           (lambda (bw)
                                                             (unless (yielded?)
                                                               (let ((body (lambda ()
                                                                             (set! (gpu-program-last-plan-linear? prog) #f)
                                                                             (pre-wired-expert-slab-driver-prewarm-inram-ind-cache!
                                                                               pdrv tenc (list bw) (list pos-h)
                                                                               certs-opt: '(bounded-kl)))))
                                                                 (if (and cs32 (procedure? with-mode!)
                                                                          (or (shortlist-prewarm-mode-tag-required? #t pos-h) #t))
                                                                   (with-mode! cs32 tenc #t #f bw pos-h body)
                                                                   (let ((nops (:- (gpu-prog-op-count prog) :fixnum)))
                                                                     (dynamic-wind
                                                                       (lambda () (graph-tape-run-pre-submit! tenc 0 nops bw pos-h #t 0))
                                                                       body
                                                                       (lambda () (graph-tape-run-pre-submit! tenc 0 nops 1 0 #t 0))))))))
                                                           '(8 16))))
                                                     '(0 256))))
                                               '(0 1)))
                                           (lambda ()
                                             (graph-tape-set-rewriter-subtag! tenc 'fp16-amx #f)
                                             (graph-tape-clear-shortlist! tenc))))))
                                 (when (and ir? (not (yielded?)))
                                   (cond
                                     ((and (fx>= q6-bid 0) (fx>= q6-len kfr))
                                      (for-each
                                        (lambda (k-eff)
                                          (when (and (not (yielded?)) (fx<= k-eff q6-len))
                                            (warm-bkl-fp16!
                                              (lambda () (graph-tape-set-shortlist-q6kgpu! tenc slbid k-eff q6-bid q6-len)))))
                                        (list 8192 16384 32768 65536 kfr)))
                                     ((and (fx>= q4-bid 0) (fx>= kdrf 8192))
                                      (warm-bkl-fp16! (lambda () (graph-tape-set-shortlist! tenc slbid kfr)))
                                      (for-each
                                        (lambda (k-eff)
                                          (when (and (not (yielded?)) (fx<= k-eff kdrf))
                                            (warm-bkl-fp16!
                                              (lambda () (graph-tape-set-shortlist! tenc slbid k-eff q4-bid k-eff)))))
                                        '(8192 16384 32768 65536)))
                                     (else
                                      (warm-bkl-fp16! (lambda () (graph-tape-set-shortlist! tenc slbid kfr))))))))
                             (lambda ()
                               (gpu-prog-set-stage-slot! prog old-slot)
                               (graph-tape-set-rewriter-subtag! tenc 'fp16-amx #f)
                               (graph-tape-clear-shortlist! tenc)
                               (set! (gpu-program-last-plan-linear? prog) saved-lin?)
                               (set! (graph-tape-encoder-cache-hits tenc) saved-hits)
                               (set! (graph-tape-encoder-cache-misses tenc) saved-misses)))))))
                   (when (and ir? bg-warm? (not (yielded?)))
                     (with-catch
                       (lambda (_e) (void))
                       (lambda ()
                         (let ((pw-fn        (.@ (.@ FullRtWorkerFeatures. idwr-nodecode-collapse) prewarm-shortlist-tapes!))
                               (saved-hits   (:- (graph-tape-encoder-cache-hits tenc) :fixnum))
                               (saved-misses (:- (graph-tape-encoder-cache-misses tenc) :fixnum)))
                           (when (procedure? pw-fn)
                             (dynamic-wind
                               void
                               (lambda () (pw-fn prog tenc vsz))
                               (lambda ()
                                 (set! (graph-tape-encoder-cache-hits tenc) saved-hits)
                                 (set! (graph-tape-encoder-cache-misses tenc) saved-misses)))))))))))
             df)
           (begin
             (concurrent-table-set! +full-rt-dflash-cache+ prog 'unavailable)
             #f)))))))

;; Per-chunk OOPP/flat prefill hook grounding aligned trailing prompt chunks into DFlash KV.
(def (full-rt-wave-session-dflash-post-chunk-hook prog)
  (let* ((jl (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (and ((.@ jl dflash-engine?) df) ((.@ jl dflash-has-weights?) df)
         (let ((on-ch! (.@ jl dflash-on-prefill-chunk!)))
           (lambda (_p c0 cb tot)
             (on-ch! df c0 cb tot)
             (void))))))

;; Trailing prompt window required by DFlash post-chunk grounding (`CE-SW-4`):
;; bounds OOPP-compacted trailing window to `tail-len` (`256`) so interior 4K chunks
;; keep full N=2 async Metal double-buffering with zero redundant DFlash rebases.
(def (full-rt-wave-session-dflash-post-chunk-window prog) => :fixnum
  (let* ((jl (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (if (and ((.@ jl dflash-engine?) df) ((.@ jl dflash-has-weights?) df))
      (let ((base-win (fxmax 64 (fx- ((.@ jl dflash-max-ctx) df) ((.@ jl dflash-block-size) df)))))
        (:- ((.@ jl dflash-effective-post-chunk-window) (and (oopp-prefill-enabled?) #t) base-win 256) :fixnum))
      0)))

;; Dyadic prefill coherence (`EC-1`): purge stale prior-turn KV beyond `saved-toks`,
;; reset adaptive horizon on fresh prompt turns, and ground remaining prefill tail rows.
(def (full-rt-wave-session-sync-dflash-prefill! prog (saved-toks : :fixnum := 0)) => :void
  (let* ((jl (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (when (and ((.@ jl dflash-engine?) df) ((.@ jl dflash-has-weights?) df))
      ((.@ jl dflash-sync-turn-prefill!) df saved-toks)))
  (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (when (and (pre-wired-expert-slab-driver? pdrv)
               (pre-wired-expert-slab-driver-inram-strided? pdrv))
      (pre-wired-expert-slab-driver-refresh-hot-swizzle! pdrv 64)))
  (void))

(def (full-rt-wave-session-dflash-stats prog)
  (let* ((jl (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (and ((.@ jl dflash-engine?) df) ((.@ jl dflash-stats) df))))

(def (full-rt-wave-session-dflash-active? prog) => :boolean
  (let* ((jl (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (and ((.@ jl dflash-engine?) df) ((.@ jl dflash-has-weights?) df) #t)))

;; Exact post-force-close DFlash KV coordinate parity sync
;; (`NeuralDrafterDominanceForceCloseParityAndPrefillClosureLaw.lean` Section 2):
;; rolls back any Stage-1 overshoot beyond `gpu-prog-pos` and grounds newly synced
;; forced-close tokens so `dflash_abs_pos == gpu_prog_pos` bit-for-bit before Pass 2.
(def (full-rt-wave-session-sync-dflash-forced-span! prog) => :void
  (let* ((jl (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (when (and ((.@ jl dflash-engine?) df) ((.@ jl dflash-has-weights?) df))
      ((.@ jl dflash-rollback-ctx!) df (:- (gpu-prog-pos prog) :fixnum))
      ((.@ jl dflash-sync-prefill-context!) df)))
  (void))

(def (full-rt-wave-session-warm-prime-dflash! prog (anchor-tok : :fixnum := 4)) => :void
  (let* ((jl (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (when (and ((.@ jl dflash-engine?) df) ((.@ jl dflash-has-weights?) df))
      ;; Warm DFlash ground(16) + block diffusion once during silence-warm (`130ms -> 1.2ms` Turn-1 ground!)
      (with-catch
        (lambda (_e) (void))
        (lambda () ((.@ jl dflash-on-prefill-chunk!) df 0 16 16)))
      (let ((ot (make-s32vector 16 0))
            (op (make-s32vector 16 0)))
        ((.@ jl dflash-propose-tree!) df anchor-tok ot op ((.@ jl dflash-block-size) df) #t #t))))
  (void))

(def (full-rt-wave-session-reset-dflash! prog) => :void
  (let* ((jl (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (when ((.@ jl dflash-engine?) df)
      ((.@ jl dflash-reset!) df)
      ((.@ jl dflash-clear-telemetry!) df)))
  (void))

(def (full-rt-wave-session-rollback-dflash! prog (target-pos : :fixnum)) => :void
  (let* ((jl (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (when ((.@ jl dflash-engine?) df)
      ((.@ jl dflash-rollback-ctx!) df target-pos)))
  (void))

(def (full-rt-wave-session-reset-dflash-telemetry! prog) => :void
  (let* ((jl (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (when ((.@ jl dflash-engine?) df)
      ((.@ jl dflash-clear-telemetry!) df)))
  (void))
