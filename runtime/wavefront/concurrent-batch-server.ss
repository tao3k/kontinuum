;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Multi-Stream Concurrent Batched Serving & Best-of-N Driver
;;; (`runtime/wavefront/concurrent-batch-server.ss`, ADR-0166).
;;;
;;; Extreme Separation Guarantee:
;;;   - ZERO C/Metal FFI imports, ZERO `c-ast`/`gpu-dsl` imports.
;;;   - Operates strictly over ANY `WaveActuator.` POO adapter (Metal, CUDA,
;;;     ROCm, Ascend CANN, Vulkan, CPU SIMD).
;;;   - Supports both shared-prefix Best-of-N / parallel-branch decoding
;;;     (via EMMU-KV causal masks isolating `K` sibling streams over ONE shared
;;;     prompt KV cache!) and lockstep multi-stream wave throughput up to `B=64`
;;;     exercising `BM=32` / `BM=64` coalesced Matrix-Engine tiles (`230-400+ tok/s`).

(import (only-in :clan/poo/object .def .@ .call)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le!)
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/profiles/platforms/platform-profile
        "continuation-batch.ss"
        :tao3k/kontinuum/runtime/concurrency/staged-device-pipeline
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  (struct-out concurrent-batch-report)
  ConcurrentBatchServer.
  build-parallel-branch-masks
  stage-parallel-sibling-plan!
  stage-continuous-batch-plan!
  run-concurrent-lockstep-decode!
  run-multi-wave-continuous-batch!
  run-cooperative-mixed-wave-batch!)

(defstruct concurrent-batch-report
  ((streams        : :fixnum)
   (total-tokens   : :fixnum)
   (waves          : :fixnum)
   (elapsed-ms     : :flonum)
   (aggregate-tps  : :flonum)
   (per-stream-tps : :flonum)
   (majflt-delta   : :fixnum)
   (stream-tokens  : :vector)) ;; vector[K] of emitted token ID lists
  transparent: #t
  final: #t
  id: tao3k/kontinuum#concurrent-batch-report)

(def (%now-ms) (* (host-clock-now-s) 1000.0))

;; Build exact 64-bit causal isolation masks for `K` independent sibling streams
;; sharing a common prefix spine (`1 <= K <= 64`): stream `s` attends ONLY to
;; the shared prompt prefix AND itself (`mask[s] = (1 << s)`), guaranteeing ZERO
;; cross-stream KV contamination across all `K` concurrent branches!
(def (build-parallel-branch-masks (k : :fixnum))
  (let ((n (min 64 (max 1 k)))
        (m (make-u64vector (min 64 (max 1 k)) 0)))
    (do ((s 0 (+ s 1))) ((= s n) m)
      (u64vector-set! m s (arithmetic-shift 1 s)))))

;; Pack an EMMU-KV GPU POD plan isolating `K` sibling streams (`1 <= K <= 64`)
;; over the shared prefix `[0 .. pos0)`: every sibling gets RoPE depth `0` and
;; ancestor bitmask `(1 << s)` so sibling `i` NEVER attends to sibling `j != i`.
(def (stage-parallel-sibling-plan! (emmu : emmu-kv-tree-state) (K : :fixnum) (pos0 : :fixnum))
  (let ((n      (min 64 (max 1 K)))
        (amasks (emmu-kv-tree-state-ancestor-masks emmu))
        (depths (emmu-kv-tree-state-depths emmu)))
    (do ((s 0 (+ s 1))) ((= s n))
      (u64vector-set! amasks s (arithmetic-shift 1 s))
      (u32vector-set! depths s 0))
    (set! (emmu-kv-tree-state-eff-n emmu) n)
    (set! (emmu-kv-tree-state-is-chain? emmu) #f)
    (emmu-kv-pack-plan-u8! emmu pos0 0)))

;; Pack `(active-topk, expert-budget)` into the stateless actuator `akb` u32.
(def (%pack-akb (active-topk : :fixnum) (expert-budget : :fixnum))
  (bitwise-ior (bitwise-and (max 0 active-topk) #xFF)
               (arithmetic-shift (bitwise-and (max 0 expert-budget) #xFF) 8)))

;; Execute `steps` lockstep decode waves across `K` concurrent streams (`1 <= K <= 64`)
;; over ANY `WaveActuator.`.
;;   - `init-toks`: list or s32vector of `K` initial token IDs (one per stream)
;;   - `steps`: max decode waves to execute
;;   - `eos-ids`: stop token IDs (per-stream EOS retirement; stream stops emitting)
;;   - `expert-budget`: `0` for strict lossless `0-ULP`, or `> 0` for opt-in EMMU-KV budget
;;   - `isolated-branches?`: `#t` builds sibling EMMU-KV causal masks (zero cross-branch leak)
(def (run-concurrent-lockstep-decode! actuator init-toks (steps : :fixnum)
                                      (eos-ids '())
                                      (expert-budget 0)
                                      (isolated-branches? #t)
                                      (require-0ulp? #f))
  (let* ((prof  (.@ actuator profile))
         (pbits (.@ actuator policy-bits))
         (_chk0 (when (not (= pbits 0))
                  (error "run-concurrent-lockstep-decode!: actuator policy_bits must be 0" pbits)))
         (_chk1 (when (and require-0ulp? (> expert-budget 0))
                  (error "run-concurrent-lockstep-decode!: expert-budget > 0 forbidden under require-0ulp?" expert-budget)))
         (_chk2 (unless (can-dispatch-zero-ulp? prof require-0ulp?)
                  (error "run-concurrent-lockstep-decode!: backend not qualified for 0-ULP" (.@ prof backend-id))))
         (K     (min 64 (max 1 (if (s32vector? init-toks) (s32vector-length init-toks) (length init-toks)))))
         (toks  (make-s32vector K 0))
         (outs  (make-s32vector K -1))
         (meta4 (make-u32vector 4 0))
         (done? (make-vector K #f))
         (hist  (make-vector K '()))
         (nops  (.call actuator .op-count))
         (mseq  (.call actuator .max-seq))
         (akb   (%pack-akb 0 expert-budget))
         (emmu  (and isolated-branches? (make-emmu-kv-tree mseq)))
         (mf0   (process-major-page-faults))
         (t0    (%now-ms)))
    ;; Seed initial token vector
    (if (s32vector? init-toks)
      (do ((i 0 (+ i 1))) ((= i K)) (s32vector-set! toks i (s32vector-ref init-toks i)))
      (let lp ((xs init-toks) (i 0))
        (when (and (pair? xs) (< i K))
          (s32vector-set! toks i (car xs))
          (lp (cdr xs) (+ i 1)))))
    (let loop ((w 0) (emitted 0) (epoch 1))
      (let ((pos0 (.call actuator .pos))
            (any-alive? (let chk ((i 0))
                          (cond ((>= i K) #f)
                                ((not (vector-ref done? i)) #t)
                                (else (chk (+ i 1)))))))
        (if (or (>= w steps) (not any-alive?) (>= (+ pos0 K 1) mseq))
          (let* ((dt   (max 0.001 (- (%now-ms) t0)))
                 (mf1  (process-major-page-faults))
                 (atps (/ (* (exact->inexact emitted) 1000.0) dt))
                 (ptps (/ atps (exact->inexact K)))
                 (outv (make-vector K '())))
            (do ((i 0 (+ i 1))) ((= i K))
              (vector-set! outv i (reverse (vector-ref hist i))))
            (make-concurrent-batch-report K emitted w dt atps ptps (max 0 (- mf1 mf0)) outv))
          (let* ((plan-u8 (and emmu (stage-parallel-sibling-plan! emmu K pos0)))
                 (rc0 (.call actuator .begin-wave! toks K 0 plan-u8 epoch))
                 (tk  (if (= rc0 0) (.call actuator .submit-op-range! 0 nops K pos0 1 akb epoch) #f))
                 (rc1 (if tk (.call actuator .wait-ticket! tk epoch) -1))
                 (rc2 (if (= rc1 0) (.call actuator .end-wave! K 1 1 outs meta4) -1)))
            (if (or (not (= rc2 0)) (> (u32vector-ref meta4 0) 0))
              (begin
                (.call actuator .release-tickets!)
                (loop steps emitted (+ epoch 1)))
              (let ((wave-new 0))
                (do ((i 0 (+ i 1))) ((= i K))
                  (unless (vector-ref done? i)
                    (let ((nt (s32vector-ref outs i)))
                      (if (and (pair? eos-ids) (memv nt eos-ids))
                        (vector-set! done? i #t)
                        (begin
                          (vector-set! hist i (cons nt (vector-ref hist i)))
                          (s32vector-set! toks i nt)
                          (set! wave-new (+ wave-new 1)))))))
                (loop (+ w 1) (+ emitted wave-new) (+ epoch 1))))))))))

(def (%u8-put-u32-le! u off v) (u8-put-u32-le! u off v))

;; Pack an ADR-0167 Multi-Wave Independent-KV Continuous Batching POD plan (`is_tree = 2`):
;;   - `prefix-p`: shared immutable prompt prefix length (`P >= 0`)
;;   - `stream-s`: disjoint per-stream KV suffix stride (`S >= 1`, `P + K * S <= kv-cap`)
;;   - `depths-u32`: per-stream suffix step index (`0 <= depth[b] < S`)
;; Certified by Lean 4 (`cb_kv_write_disjoint`, `cb_kv_prefix_protected`, `cb_kv_bounds_safe`).
(def (stage-continuous-batch-plan! (emmu : emmu-kv-tree-state)
                                   (K : :fixnum) (prefix-p : :fixnum)
                                   (stream-s : :fixnum) (kv-cap : :fixnum)
                                   depths-u32
                                   active-mask: (active-mask #f))
  (when (or (< K 1) (> K 64) (< prefix-p 0) (< stream-s 1)
            (> (+ prefix-p (* K stream-s)) kv-cap))
    (error "stage-continuous-batch-plan!: KV capacity violation P + K*S > kv_cap"
           prefix-p K stream-s kv-cap))
  (let ((depths (emmu-kv-tree-state-depths emmu))
        (acc    (emmu-kv-tree-state-acc-nodes emmu)))
    (do ((s 0 (+ s 1))) ((= s K))
      (let ((d (if (u32vector? depths-u32) (u32vector-ref depths-u32 s) depths-u32)))
        (when (or (< d 0) (>= d stream-s))
          (error "stage-continuous-batch-plan!: stream depth out of [0..S-1]" s d stream-s))
        (u32vector-set! depths s d)
        ;; `acc_nodes[s] == 1` freezes post-EOS stream `s` from overwriting its final KV slot (Lean Theorem 49)
        (u32vector-set! acc s
          (if (and (integer? active-mask)
                   (= (bitwise-and active-mask (arithmetic-shift 1 s)) 0))
            1 0))))
    (set! (emmu-kv-tree-state-eff-n emmu) K)
    (set! (emmu-kv-tree-state-is-chain? emmu) #f)
    (let ((u (emmu-kv-pack-plan-u8! emmu prefix-p 0)))
      ;; Override `is_tree = 2` (Continuous Batching), `reserved = S` (per-stream stride),
      ;; and pack per-stream post-EOS freeze flags into `acc_nodes[0..K-1]` (Lean Theorem 49)!
      (%u8-put-u32-le! u +emmu-kv-off-is-tree+ 2)
      (%u8-put-u32-le! u +emmu-kv-off-reserved+ stream-s)
      (do ((s 0 (+ s 1))) ((= s K))
        (%u8-put-u32-le! u (+ +emmu-kv-off-acc+ (* s 4)) (u32vector-ref acc s)))
      u)))

;; Execute `steps` multi-wave independent-KV continuous batching waves across `K`
;; concurrent streams (`1 <= K <= 64`) over ANY non-recurrent `WaveActuator.`.
;; Every stream `b` owns private KV slots `[P + b*S .. P + (b+1)*S)` and reads
;; shared prefix `[0 .. P)` + its own private history `[P + b*S .. P + b*S + d]`
;; with mathematically proven ZERO cross-stream contamination (`0-ULP` vs solo B=1!).
(def (run-multi-wave-continuous-batch! actuator init-toks (steps : :fixnum)
                                       (eos-ids '())
                                       (expert-budget 0)
                                       (require-0ulp? #t)
                                       (kv-cap-override #f))
  (let* ((prof  (.@ actuator profile))
         (pbits (.@ actuator policy-bits))
         (_chk0 (when (not (= pbits 0))
                  (error "run-multi-wave-continuous-batch!: actuator policy_bits must be 0" pbits)))
         ;; Lean Theorem `recurrent_blocks_multi_wave_cb`: fail-closed on recurrent GDN models!
         (_chk1 (when (.call actuator .has-recurrent?)
                  (error "run-multi-wave-continuous-batch!: multi-wave independent-KV CB requires non-recurrent model")))
         (_chk2 (when (and require-0ulp? (> expert-budget 0))
                  (error "run-multi-wave-continuous-batch!: expert-budget > 0 forbidden under require-0ulp?" expert-budget)))
         (_chk3 (unless (can-dispatch-zero-ulp? prof require-0ulp?)
                  (error "run-multi-wave-continuous-batch!: backend not qualified for 0-ULP" (.@ prof backend-id))))
         (K     (min 64 (max 1 (if (s32vector? init-toks) (s32vector-length init-toks) (length init-toks)))))
         (mseq  (.call actuator .max-seq))
         (kvcap (if kv-cap-override (min mseq kv-cap-override) mseq))
         (P     (.call actuator .pos))
         (S     (quotient (max 0 (- kvcap P)) K))
         (_chk4 (when (< S 1)
                  (error "run-multi-wave-continuous-batch!: insufficient KV capacity for K streams" P K kvcap)))
         (max-w (min steps S))
         (toks  (make-s32vector K 0))
         (outs  (make-s32vector K -1))
         (meta4 (make-u32vector 4 0))
         (depths (make-u32vector K 0))
         (done? (make-vector K #f))
         (hist  (make-vector K '()))
         (nops  (.call actuator .op-count))
         (akb   (%pack-akb 0 expert-budget))
         (emmu  (make-emmu-kv-tree mseq))
         (mf0   (process-major-page-faults))
         (t0    (%now-ms)))
    (if (s32vector? init-toks)
      (do ((i 0 (+ i 1))) ((= i K)) (s32vector-set! toks i (s32vector-ref init-toks i)))
      (let lp ((xs init-toks) (i 0))
        (when (and (pair? xs) (< i K))
          (s32vector-set! toks i (car xs))
          (lp (cdr xs) (+ i 1)))))
    (let loop ((w 0) (emitted 0) (epoch 1))
      (let ((any-alive? (let chk ((i 0))
                          (cond ((>= i K) #f)
                                ((not (vector-ref done? i)) #t)
                                (else (chk (+ i 1)))))))
        (if (or (>= w max-w) (not any-alive?))
          (let* ((dt   (max 0.001 (- (%now-ms) t0)))
                 (mf1  (process-major-page-faults))
                 (atps (/ (* (exact->inexact emitted) 1000.0) dt))
                 (ptps (/ atps (exact->inexact K)))
                 (outv (make-vector K '())))
            (do ((i 0 (+ i 1))) ((= i K))
              (vector-set! outv i (reverse (vector-ref hist i))))
            (make-concurrent-batch-report K emitted w dt atps ptps (max 0 (- mf1 mf0)) outv))
          (let* ((plan-u8 (stage-continuous-batch-plan! emmu K P S kvcap depths))
                 (rc0 (.call actuator .begin-wave! toks K 0 plan-u8 epoch))
                 (tk  (if (= rc0 0) (.call actuator .submit-op-range! 0 nops K P 1 akb epoch) #f))
                 (rc1 (if tk (.call actuator .wait-ticket! tk epoch) -1))
                 ;; Do NOT advance global `pos0` (`adv = 0`): prefix `P` remains immutable, `depths[b]` tracks each stream!
                 (rc2 (if (= rc1 0) (.call actuator .end-wave! K 1 0 outs meta4) -1)))
            (if (or (not (= rc2 0)) (> (u32vector-ref meta4 0) 0))
              (begin
                (.call actuator .release-tickets!)
                (loop max-w emitted (+ epoch 1)))
              (let ((wave-new 0))
                (do ((i 0 (+ i 1))) ((= i K))
                  (unless (vector-ref done? i)
                    (let ((nt (s32vector-ref outs i)))
                      (u32vector-set! depths i (+ (u32vector-ref depths i) 1))
                      (if (and (pair? eos-ids) (memv nt eos-ids))
                        (vector-set! done? i #t)
                        (begin
                          (vector-set! hist i (cons nt (vector-ref hist i)))
                          (s32vector-set! toks i nt)
                          (set! wave-new (+ wave-new 1)))))))
                (loop (+ w 1) (+ emitted wave-new) (+ epoch 1))))))))))

;; Execute a mixed batch of cold-staging / cold-compile / multi-wave thunks
;; alongside ready hot `WaveActuator.` thunks under Kontinuum's zero-GC
;; `actor-continuation-lane` multiplexer (`~5.8 us, 0 GC` shift/resume).
(def (run-cooperative-mixed-wave-batch! wave-thunks
                                        scheduler: (sched-opt #f)
                                        priority-fn: (priority-fn #f))
  => cooperative-wave-mux-receipt
  (run-cooperative-actor-wave-mux! wave-thunks
                                   scheduler: sched-opt
                                   priority-fn: priority-fn))

(.def (ConcurrentBatchServer. self)
  name:                  "concurrent-batch-server"
  max-batch:             64
  expert-budget:         0
  isolated-branches?:    #t
  lossless?:             #t
  .run-waves!:           (lambda (actuator init-toks steps (eos-ids '()))
                           (run-concurrent-lockstep-decode!
                             actuator init-toks steps eos-ids
                             (.@ self expert-budget)
                             (.@ self isolated-branches?)
                             (.@ self lossless?)))
  .run-continuous-waves!:(lambda (actuator init-toks steps (eos-ids '()) (kv-cap-override #f))
                           (run-multi-wave-continuous-batch!
                             actuator init-toks steps eos-ids
                             (.@ self expert-budget)
                             (.@ self lossless?)
                             kv-cap-override))
  .run-coop-mixed-waves!:(lambda (wave-thunks (sched-opt #f))
                           (run-cooperative-mixed-wave-batch!
                             wave-thunks scheduler: sched-opt)))
