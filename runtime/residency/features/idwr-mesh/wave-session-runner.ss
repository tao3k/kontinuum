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
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
                 current-epistemic-collapse-think-oopp-spec)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
                 dflash-block-engine? dflash-block-engine-has-weights? dflash-block-engine-ctx-len
                 dflash-block-engine-max-ctx dflash-block-engine-tap-max-rows
                 dflash-block-engine-governor-set!
                 dflash-engine-create dflash-engine-load-safetensors!
                 dflash-engine-install-tap-hook! dflash-engine-ground-context!
                 dflash-engine-ground-context-rows! dflash-engine-reset!
                 dflash-engine-rollback-ctx! dflash-engine-stats)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 model-session-encode-text model-session-ranked-shortlist-core
                 model-session-mtp-draft-fn model-session-mtp-advance!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos gpu-prog-max-seq)
        (only-in :tao3k/kontinuum/runtime/wavefront/exact-lmhead-pruner
                 exact-lmhead-pruner-for-prog exact-lmhead-pruner-unregister-prog!)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? c4-rewriter-stack-super32-bank
                 c4-rewriter-stack-active-logit-entropy-sensor)
        (only-in :tao3k/kontinuum/runtime/wavefront/logit-entropy-sensor
                 logit-entropy-sensor? logit-entropy-sensor-stats)
        (only-in :tao3k/kontinuum/runtime/config/cli-bridge
                 active-serve-dynamical-stability-desc
                 active-serve-dynamical-stability-enabled?
                 active-serve-dynamical-stability-enabled-for-profile?)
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
  full-rt-wave-session-sync-dflash-prefill!
  full-rt-wave-session-release!
  full-rt-wave-session-stats
  full-rt-wave-session-dflash-stats
  full-rt-wave-session-entropy-gov
  full-rt-wave-session-stability-stats
  full-rt-wave-session-run-stream!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

;; Per-`prog` persistent `EpistemicWaveSession`, `DFlashBlockDrafter.`, & opt-in `stability-wavefront-bridge` caches.
(def +full-rt-wave-session-cache+ (make-concurrent-table 8 eq? eq?-hash))
(def +full-rt-dflash-cache+ (make-concurrent-table 8 eq? eq?-hash))
(def +full-rt-stability-bridge-cache+ (make-concurrent-table 8 eq? eq?-hash))

(def (full-rt-wave-session-release! prog) => :void
  (when prog
    (concurrent-table-delete! +full-rt-wave-session-cache+ prog)
    (concurrent-table-delete! +full-rt-dflash-cache+ prog)
    (concurrent-table-delete! +full-rt-stability-bridge-cache+ prog)
    (exact-lmhead-pruner-unregister-prog! prog))
  (void))

;; Load & attach declarative `DFlashBlockDrafter.` checkpoint once per `prog` and install tap hook on `tenc`.
;; SB-16: Always wire `model-session-ranked-shortlist-core` (`32768` multilingual CJK+code shortlist)
;; when `rt-opt` is supplied and sync `entropy-gov` with the live `EpistemicWaveSession`.
(def (full-rt-wave-session-ensure-dflash! prog tenc dflash-path-opt (rt-opt #f))
  (let ((cur (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (cond
      ((dflash-block-engine? cur)
       (let ((ws (concurrent-table-ref +full-rt-wave-session-cache+ prog #f)))
         (when ws
           (dflash-block-engine-governor-set! cur (epistemic-wave-session-entropy-gov ws))
           (pb-session-attach-dflash! ws cur)))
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
              (df-ids (and rt-opt (not fv?)
                           (model-session-ranked-shortlist-core rt-opt df-kfr 0.26 0.68)))
              (ws     (concurrent-table-ref +full-rt-wave-session-cache+ prog #f))
              (egov   (and ws (epistemic-wave-session-entropy-gov ws)))
              (df     (dflash-engine-create prog
                        governor: egov
                        block-size: df-blk
                        max-ctx: (:- (.@ pol default-max-ctx) :fixnum)
                        max-frspec-k: df-kfr
                        frspec-ids-opt: df-ids)))
         (if (and (dflash-block-engine? df) (dflash-engine-load-safetensors! df dflash-path-opt))
           (begin
             (when tenc (dflash-engine-install-tap-hook! df tenc))
             (concurrent-table-set! +full-rt-dflash-cache+ prog df)
             (when ws (pb-session-attach-dflash! ws df))
             df)
           (begin
             (concurrent-table-set! +full-rt-dflash-cache+ prog 'unavailable)
             #f)))))))

;; SB-16: Ground all newly prefilled prompt rows (`min(delta, tap-max-rows, ctx-room)`)
;; into DFlash's context KV immediately after prefill, resetting/rolling back cleanly on
;; fresh turns (`saved-toks = 0`) or multi-turn LCP continuation (`saved-toks > 0`).
(def (full-rt-wave-session-sync-dflash-prefill! prog (saved-toks : :fixnum := 0)) => :void
  (let ((df (and prog (concurrent-table-ref +full-rt-dflash-cache+ prog #f))))
    (when (and (dflash-block-engine? df) (dflash-block-engine-has-weights? df))
      (if (fx<= saved-toks 0)
        (dflash-engine-reset! df)
        (dflash-engine-rollback-ctx! df saved-toks))
      (let* ((pos  (:- (gpu-prog-pos prog) :fixnum))
             (clen (dflash-block-engine-ctx-len df))
             (need (fxmax 0 (fx- pos clen)))
             (room (fxmax 0 (fx- (dflash-block-engine-max-ctx df) (fx+ clen 128))))
             (gn   (fxmin need (fxmin (dflash-block-engine-tap-max-rows df) room))))
        (when (fx> gn 0)
          (dflash-engine-ground-context-rows! df #f gn 0)))))
  (void))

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

;; Append `n-toks` from `acc` into fixed 64-slot rolling tail ring; return new filled len <= 64.
(def (%rolling-tail-push! (tail : :s32vector) (tlen : :fixnum)
                          (acc : :s32vector) (n-toks : :fixnum)) => :fixnum
  (let ((cap (s32vector-length tail)))
    (let lp ((i 0 :- :fixnum) (len tlen :- :fixnum))
      (if (fx>= i n-toks)
        len
        (let ((tk (s32vector-ref acc i)))
          (if (fx< len cap)
            (begin
              (s32vector-set! tail len tk)
              (lp (fx+ i 1) (fx+ len 1)))
            (begin
              (do ((j 1 (fx+ j 1))) ((fx>= j cap))
                (s32vector-set! tail (fx- j 1) (s32vector-ref tail j)))
              (s32vector-set! tail (fx- cap 1) tk)
              (lp (fx+ i 1) cap))))))))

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
       (dflash-path-opt #f)
       (stab-br-opt #f)
       (profile-id-opt #f))
  (let* ((ws    (full-rt-wave-session-ensure! prog tenc tjb-opt eos-ids rt-opt))
         (df    (full-rt-wave-session-ensure-dflash! prog tenc dflash-path-opt rt-opt))
         (jl    (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (ds    (.@ FullRtWorkerFeatures. dynamical-stability))
         (stab  (%full-rt-ensure-stability-bridge! prog stab-br-opt profile-id-opt))
         (s-tail (and stab (make-s32vector 64 0)))
         (s-tlen 0)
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
      (dflash-block-engine-governor-set! df (epistemic-wave-session-entropy-gov ws))
      (pb-session-attach-dflash! ws df)
      (let* ((pos  (:- (gpu-prog-pos prog) :fixnum))
             (clen (dflash-block-engine-ctx-len df)))
        (when (fx> clen pos) (dflash-engine-rollback-ctx! df pos))
        (when (and (fx= (dflash-block-engine-ctx-len df) 0) (fx> pos 0))
          (let* ((room (fxmax 0 (fx- (dflash-block-engine-max-ctx df) 128)))
                 (gn   (fxmin pos (fxmin (dflash-block-engine-tap-max-rows df) room))))
            (when (fx> gn 0) (dflash-engine-ground-context-rows! df #f gn 0))))))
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
                      (let ((stop-by-stability?
                              (if (not stab)
                                #f
                                (begin
                                  (set! s-tlen (%rolling-tail-push! s-tail s-tlen acc n-acc))
                                  (let* ((per? ((.@ ds detect-periodic-tail?) s-tail s-tlen 8 2))
                                         (exh? (%full-rt-sensor-info-exhausted? c4-opt))
                                         (ev   ((.@ ds make-evidence)
                                                #f                       ;; legal-close?
                                                #f                       ;; eos-hazard-active?
                                                (or per? exh?)           ;; innovation-exhausted?
                                                per?                     ;; centered-recurrence?
                                                (not per?)               ;; ast-cursor-advanced?
                                                (if per? 2 0)            ;; sustained-loop-periods
                                                (fxmax 0 (fx- em n-acc)) ;; recurrence-origin
                                                #t))                     ;; has-matching-gdn-snap?
                                         (rcpt ((.@ ds step-wave!)
                                                stab ev
                                                d-obs: (if per? 0 64)
                                                periodic-draft-span?: per?
                                                raw-draft-len: spec-n))
                                         (reg  ((.@ ds receipt-regime) rcpt)))
                                    (when (fx> n-acc 1)
                                      ((.@ ds commit-partial-wave!) stab (fx- n-acc 1) (fx- n-acc 1)))
                                    (or (eq? reg 'clean-stop-graceful)
                                        (eq? reg 'clean-stop-with-closure)))))))
                        (flush-wave!)
                        (when stab
                          ((.@ ds advance-egress!) stab em))
                        (if stop-by-stability?
                          (begin
                            (fls! ws)
                            (when (trace-jit-wave-bridge? tjb-opt)
                              (trace-jit-bridge-flush-tail! tjb-opt))
                            (vector em (fx+ waves 1) next-dp next-da
                                    (flmax 0.01 (fl- (%now-ms) t0))))
                          (lp (s32vector-ref acc (fx- n-acc 1))
                              em (fx+ waves 1) next-dp next-da)))
                      (let ((tk (s32vector-ref acc i)))
                        (if (memv tk eos-ids)
                          (begin
                            (flush-wave!)
                            (when stab
                              ((.@ ds advance-egress!) stab em))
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
                                (when stab
                                  ((.@ ds advance-egress!) stab (fx+ em 1)))
                                (fls! ws)
                                (vector (fx+ em 1) (fx+ waves 1) next-dp next-da
                                        (flmax 0.01 (fl- (%now-ms) t0))))
                              (scan (fx+ i 1) (fx+ em 1)))))))))))))))))
