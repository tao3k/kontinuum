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
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s host-storage-file-exists?)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-config-and-taps
                 DFlashDrafterPolicy.)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
                 dflash-block-engine? dflash-block-engine-has-weights? dflash-block-engine-ctx-len
                 dflash-engine-create dflash-engine-load-safetensors! dflash-engine-refresh-frspec!
                 dflash-engine-install-tap-hook! dflash-engine-ground-context!
                 dflash-engine-rollback-ctx! dflash-engine-stats)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 model-session-encode-text
                 model-session-mtp-draft-fn model-session-mtp-advance!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos gpu-prog-max-seq)
        (only-in :tao3k/kontinuum/runtime/wavefront/exact-lmhead-pruner
                 exact-lmhead-pruner-for-prog exact-lmhead-pruner-unregister-prog!)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? c4-rewriter-stack-super32-bank)
        (only-in :tao3k/kontinuum/runtime/wavefront/super32-graph-rewriter
                 super32-layer-bank super32-layer-bank?
                 super32-layer-bank-has-admissible-layer?
                 super32-layer-bank-prepare-wave!)
        (only-in :tao3k/kontinuum/runtime/residency/epistemic-session-warmup
                 epistemic-session-mtp-roi-admissible?)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-context-wave-bridge
                 create-epistemic-context-wave-bridge
                 epistemic-context-wave-bridge?
                 epistemic-context-bridge-begin-turn!
                 epistemic-context-bridge-set-thought-delimiters!
                 epistemic-context-bridge-seed-grounded-nodes!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-bridge
                 trace-jit-wave-bridge? trace-jit-bridge-set-eos-ids!
                 trace-jit-bridge-flush-tail!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
                 epistemic-wave-session-epistemic-ctx-opt
                 epistemic-wave-session-entropy-gov
                 pb-session-attach-dflash!)
        (only-in :tao3k/kontinuum/std/lease/execution-residency-governor
                 exec-residency-current-decode-wave-admit?)
        "./full-rt-feature-assembly.ss")

(export
  full-rt-wave-session-ensure!
  full-rt-wave-session-ensure-dflash!
  full-rt-wave-session-release!
  full-rt-wave-session-stats
  full-rt-wave-session-dflash-stats
  full-rt-wave-session-entropy-gov
  full-rt-wave-session-run-stream!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

;; Per-`prog` persistent `EpistemicWaveSession` & `DFlashBlockDrafter.` caches (evicted on slot close).
(def +full-rt-wave-session-cache+ (make-concurrent-table 8 eq? eq?-hash))
(def +full-rt-dflash-cache+ (make-concurrent-table 8 eq? eq?-hash))

(def (full-rt-wave-session-release! prog) => :void
  (when prog
    (concurrent-table-delete! +full-rt-wave-session-cache+ prog)
    (concurrent-table-delete! +full-rt-dflash-cache+ prog)
    (exact-lmhead-pruner-unregister-prog! prog))
  (void))

;; Load & attach declarative `DFlashBlockDrafter.` checkpoint once per `prog` and install tap hook on `tenc`.
(def (full-rt-wave-session-ensure-dflash! prog tenc dflash-path-opt)
  (let ((cur (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (cond
      ((dflash-block-engine? cur) cur)
      ((eq? cur 'unavailable) #f)
      ((not (and prog (string? dflash-path-opt) (host-storage-file-exists? dflash-path-opt))) #f)
      (else
       (let* ((pol  DFlashDrafterPolicy.)
              (ws   (concurrent-table-ref +full-rt-wave-session-cache+ prog #f))
              (egov (and ws (epistemic-wave-session-entropy-gov ws)))
              (df   (dflash-engine-create prog
                      governor: egov
                      block-size: (:- (.@ pol default-block-size) :fixnum)
                      max-ctx: (:- (.@ pol default-max-ctx) :fixnum)
                      max-frspec-k: (:- (.@ pol default-frspec-k) :fixnum))))
         (if (and (dflash-block-engine? df) (dflash-engine-load-safetensors! df dflash-path-opt))
           (begin
             (when tenc (dflash-engine-install-tap-hook! df tenc))
             (concurrent-table-set! +full-rt-dflash-cache+ prog df)
             (when ws (pb-session-attach-dflash! ws df))
             df)
           (begin
             (concurrent-table-set! +full-rt-dflash-cache+ prog 'unavailable)
             #f)))))))

(def (full-rt-wave-session-dflash-stats prog)
  (let ((df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (and (dflash-block-engine? df) (dflash-engine-stats df))))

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
  (let ((hit (concurrent-table-ref +full-rt-wave-session-cache+ prog #f)))
    (if hit
      (begin
        (when (trace-jit-wave-bridge? tjb-opt)
          (trace-jit-bridge-set-eos-ids! tjb-opt eos-ids))
        hit)
      (let* ((jl   (.@ FullRtWorkerFeatures. jacobi-lookahead))
             (prn  (exact-lmhead-pruner-for-prog prog))
             (mtp  (%make-live-mtp-slot rt-opt prog))
             (jdrv ((.@ jl create-device-driver)
                    prog tenc max-j: 0 init-budget: 0 pruner-opt: prn sub-ms-slot: mtp))
             (ecb  (create-epistemic-context-wave-bridge prog pruner-opt: prn))
             (ws   ((.@ jl create-epistemic-session)
                    jdrv trace-jit-opt: tjb-opt epistemic-ctx-opt: ecb)))
        (when (trace-jit-wave-bridge? tjb-opt)
          (trace-jit-bridge-set-eos-ids! tjb-opt eos-ids))
        (let ((df (concurrent-table-ref +full-rt-dflash-cache+ prog #f)))
          (when (dflash-block-engine? df)
            (pb-session-attach-dflash! ws df)))
        (concurrent-table-set! +full-rt-wave-session-cache+ prog ws)
        ws))))

(def (full-rt-wave-session-stats prog)
  (let ((ws (and prog (concurrent-table-ref +full-rt-wave-session-cache+ prog #f))))
    (and ws ((.@ (.@ FullRtWorkerFeatures. jacobi-lookahead) pb-stats) ws))))

(def (full-rt-wave-session-entropy-gov prog)
  (let ((ws (and prog (concurrent-table-ref +full-rt-wave-session-cache+ prog #f))))
    (and ws (epistemic-wave-session-entropy-gov ws))))

(def (%seed-context-bridge-turn! ws rt-opt tg-opt em-st-opt) => :void
  (let ((ecb (epistemic-wave-session-epistemic-ctx-opt ws)))
    (when (epistemic-context-wave-bridge? ecb)
      (epistemic-context-bridge-begin-turn! ecb)
      ;; Propagate model-blind `</think>` close delimiter from `think-oopp` into fact-skeleton drafter.
      (when tg-opt
        (let ((ctoks ((.@ (.@ FullRtWorkerFeatures. think-oopp) close-toks) tg-opt)))
          (when (pair? ctoks)
            (epistemic-context-bridge-set-thought-delimiters! ecb -1 (:- (car ctoks) :fixnum)))))
      ;; Seed ICS-folded / active multi-turn focal sections into grounded context drafter + pruner!
      (when (and rt-opt em-st-opt)
        (let ((ftexts ((.@ (.@ FullRtWorkerFeatures. idwr-context-folding) focal-texts) em-st-opt)))
          (when (pair? ftexts)
            (let ((specs
                    (let lp ((xs ftexts) (k 0) (acc '()))
                      (if (or (null? xs) (fx>= k 6))
                        (reverse acc)
                        (let* ((txt (car xs))
                               (tlen (if (string? txt) (string-length txt) 0)))
                          (if (and (fx>= tlen 24) (fx<= tlen 16384))
                            (let ((toks (model-session-encode-text rt-opt txt)))
                              (lp (cdr xs) (fx+ k 1)
                                  (if (pair? toks)
                                    (cons (vector "default" #f #f toks) acc)
                                    acc)))
                            (lp (cdr xs) k acc)))))))
              (when (pair? specs)
                (epistemic-context-bridge-seed-grounded-nodes!
                  ecb "default" specs clear-prev?: #f))))))))
  (void))

;; Run a greedy live streaming turn through `EpistemicWaveSession` (`pb-session-step!`).
;; Returns `(vector emitted waves draft-proposed draft-accepted elapsed-ms)` —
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
       (dflash-path-opt #f))
  (let* ((ws    (full-rt-wave-session-ensure! prog tenc tjb-opt eos-ids rt-opt))
         (df    (full-rt-wave-session-ensure-dflash! prog tenc dflash-path-opt))
         (jl    (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (step! (.@ jl pb-step!))
         (seed! (.@ jl pb-seed-tokens!))
         (beg!  (.@ jl pb-begin-turn!))
         (fls!  (.@ jl pb-flush!))
         (s32b  (and (c4-rewriter-stack? c4-opt)
                     (let ((b (c4-rewriter-stack-super32-bank c4-opt)))
                       (and (super32-layer-bank? b) b))))
         (acc   (make-s32vector 64 0))
         (t0    (%now-ms)))
    (beg! ws)
    (%seed-context-bridge-turn! ws rt-opt tg-opt em-st-opt)
    (when (pair? hist-ids) (seed! ws hist-ids))
    (when (and (dflash-block-engine? df) (dflash-block-engine-has-weights? df))
      (pb-session-attach-dflash! ws df)
      (dflash-engine-rollback-ctx! df (:- (gpu-prog-pos prog) :fixnum))
      (when (pair? hist-ids) (dflash-engine-refresh-frspec! df hist-ids))
      (when (and (fx= (dflash-block-engine-ctx-len df) 0) (fx> (:- (gpu-prog-pos prog) :fixnum) 0))
        (dflash-engine-ground-context! df 0)))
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
            (when (trace-jit-wave-bridge? tjb-opt)
              (trace-jit-bridge-flush-tail! tjb-opt))
            (vector emitted waves d-prop d-acc (flmax 0.01 (fl- (%now-ms) t0))))
          (let ((rem (fxmax 1 (fxmin 32 (fx- max-tokens emitted)))))
            (when (and s32b (fx>= pos 1024)
                       (super32-layer-bank-has-admissible-layer? (:- s32b super32-layer-bank) pos))
              (super32-layer-bank-prepare-wave! (:- s32b super32-layer-bank) pos 1 tenc: tenc))
            (let-values (((n-acc nanf _reg) (step! ws cur acc rem)))
              (if (or (fx<= n-acc 0) (fx> nanf 0))
                (begin
                  (fls! ws)
                  (when (trace-jit-wave-bridge? tjb-opt)
                    (trace-jit-bridge-flush-tail! tjb-opt))
                  (vector emitted waves d-prop d-acc (flmax 0.01 (fl- (%now-ms) t0))))
                (let* ((spec-n (fxmax 0 (fx- n-acc 1)))
                       (next-dp (fx+ d-prop spec-n))
                       (next-da (fx+ d-acc spec-n)))
                  (let scan ((i 0 :- :fixnum) (em emitted :- :fixnum))
                    (if (fx>= i n-acc)
                      (begin
                        (flush-wave!)
                        (lp (s32vector-ref acc (fx- n-acc 1))
                            em (fx+ waves 1) next-dp next-da))
                      (let ((tk (s32vector-ref acc i)))
                        (if (memv tk eos-ids)
                          (begin
                            (flush-wave!)
                            (fls! ws)
                            (when (trace-jit-wave-bridge? tjb-opt)
                              (trace-jit-bridge-flush-tail! tjb-opt))
                            (vector em (fx+ waves 1) next-dp next-da
                                    (flmax 0.01 (fl- (%now-ms) t0))))
                          (begin
                            (emit-token! tk)
                            (if (or (broken-fn) (stop-check-fn))
                              (begin
                                (flush-wave!)
                                (fls! ws)
                                (vector (fx+ em 1) (fx+ waves 1) next-dp next-da
                                        (flmax 0.01 (fl- (%now-ms) t0))))
                              (scan (fx+ i 1) (fx+ em 1)))))))))))))))))
