;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/wave-session-runner
;;;
;;; Unified Live-Streaming `EpistemicWaveSession` Runner for `full-rt-rpc`.
;;; Composes ONLY canonical Yuanxu features declared in `FullRtWorkerFeatures.`
;;; (`jacobi-lookahead` + `think-oopp`):
;;;   - Persistent per-`prog` `EpistemicWaveSession` (`jacobi-device-driver` +
;;;     shared zero-duplicate-RAM `ExactBitplaneLmHeadPruner.` + context-scoped
;;;     `W=16` `Trace-JIT` + `EpistemicContextWaveBridge` + multi-branch
;;;     `SuffixWindowTreeDrafter` + `DraftFederationArbiter`).
;;;   - Live SSE token streaming on every accepted wave span (`acc[0..n-acc-1]`).
;;;   - Seamless integration with `think-oopp` natural `</think>` snap-back
;;;     and 1-wave `R1` bounded-budget forced close.
;;;
;;; Strictly ZERO C/FFI, ZERO `server/` imports, ZERO second feature system.

(import :std/sync/concurrent
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos gpu-prog-max-seq)
        (only-in :tao3k/kontinuum/runtime/wavefront/exact-lmhead-pruner
                 exact-lmhead-pruner-for-prog exact-lmhead-pruner-unregister-prog!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-context-wave-bridge
                 create-epistemic-context-wave-bridge)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-bridge
                 trace-jit-wave-bridge? trace-jit-bridge-set-eos-ids!
                 trace-jit-bridge-flush-tail!)
        (only-in :tao3k/kontinuum/std/lease/execution-residency-governor
                 exec-residency-current-decode-wave-admit?)
        "./full-rt-feature-assembly.ss")

(export
  full-rt-wave-session-ensure!
  full-rt-wave-session-release!
  full-rt-wave-session-run-stream!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

;; Per-`prog` persistent `EpistemicWaveSession` cache (evicted cleanly on slot close).
(def +full-rt-wave-session-cache+ (make-concurrent-table 8 eq? eq?-hash))

(def (full-rt-wave-session-release! prog) => :void
  (when prog
    (concurrent-table-delete! +full-rt-wave-session-cache+ prog)
    (exact-lmhead-pruner-unregister-prog! prog))
  (void))

(def (full-rt-wave-session-ensure! prog tenc tjb-opt eos-ids)
  (let ((hit (concurrent-table-ref +full-rt-wave-session-cache+ prog #f)))
    (if hit
      (begin
        (when (trace-jit-wave-bridge? tjb-opt)
          (trace-jit-bridge-set-eos-ids! tjb-opt eos-ids))
        hit)
      (let* ((prn  (exact-lmhead-pruner-for-prog prog))
             (jdrv ((.@ (.@ FullRtWorkerFeatures. jacobi-lookahead) create-device-driver)
                    prog tenc max-j: 0 init-budget: 0 pruner-opt: prn))
             (ecb  (create-epistemic-context-wave-bridge prog pruner-opt: prn))
             (ws   ((.@ (.@ FullRtWorkerFeatures. jacobi-lookahead) create-epistemic-session)
                    jdrv trace-jit-opt: tjb-opt epistemic-ctx-opt: ecb)))
        (when (trace-jit-wave-bridge? tjb-opt)
          (trace-jit-bridge-set-eos-ids! tjb-opt eos-ids))
        (concurrent-table-set! +full-rt-wave-session-cache+ prog ws)
        ws))))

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
       (broken-fn : :procedure))
  (let* ((ws    (full-rt-wave-session-ensure! prog tenc tjb-opt eos-ids))
         (jl    (.@ FullRtWorkerFeatures. jacobi-lookahead))
         (step! (.@ jl pb-step!))
         (seed! (.@ jl pb-seed-tokens!))
         (beg!  (.@ jl pb-begin-turn!))
         (fls!  (.@ jl pb-flush!))
         (acc   (make-s32vector 64 0))
         (t0    (%now-ms)))
    (beg! ws)
    (when (pair? hist-ids) (seed! ws hist-ids))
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
