;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/quiescent-post-turn-actor
;;;
;;; SRFI-230 Lock-Free Single-Flight Background Quiescent Post-Turn Actor:
;;;   1. Decouples auxiliary-drafter CPU shortlist preparation and attachment off
;;;      the Worker turn gate (`mu`) so Turn N+1 never stalls waiting on cold
;;;      drafter loading.
;;;   2. Performs preemptible chunked post-turn thought-KV excision on
;;;      non-recurrent attention graphs while the user reads Turn N's answer,
;;;      rewinding past internal reasoning tokens and prefilling the clean
;;;      assistant continuation matching OpenAI multi-turn history so Turn N+1
;;;      achieves near-100% KV prefix reuse (`MultiturnQuiescentKvExcisionAndAsyncLifecycleLaw.lean`).
;;;   3. Yields immediately in < 1 ms whenever `active_turns > 0` or `kv_gen`
;;;      advances, preserving strict `live_kv_len == gpu_prog_pos` coherence at
;;;      every chunk boundary.

(import :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/completion-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 quiescent-think-excision-admissible?
                 quiescent-excision-next-done)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 model-session-graph
                 model-session-encode-chat-tokens
                 model-session-prefill-delta!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos gpu-prog-set-pos! gpu-prog-max-seq gpu-prog-has-recurrent?)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
                 make-metal-tape-encoder)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 current-oopp-post-chunk-hook current-oopp-post-chunk-tail-window)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-quiescent-promote!)
        (only-in :tao3k/kontinuum/runtime/wavefront/layer-residency-pipeline
                 current-silence-warm-yield?-fn)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
                 quiescent-post-turn-promote-cap)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-quiescent-promote-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? c4-rewriter-stack-q4gpu-arena)
        (only-in "../idwr-span-stream/span-stream.ss"
                 full-rt-worker-ctx
                 full-rt-worker-ctx-rt
                 full-rt-worker-ctx-active-slot
                 full-rt-worker-ctx-mu
                 full-rt-worker-ctx-c4-stack
                 full-rt-worker-ctx-live-kv-rev full-rt-worker-ctx-live-kv-rev-set!
                 full-rt-worker-ctx-live-kv-len full-rt-worker-ctx-live-kv-len-set!
                 full-rt-prog-swa-ring-slack)
        "full-rt-feature-assembly.ss"
        "runtime-module-graph.ss"
        "wave-session-runner.ss"
        "full-rt-slot-orchestrator.ss"
        "worker-tier1-trim-actor.ss")

(export
  full-rt-spawn-quiescent-post-turn!)

(declare (block) (standard-bindings) (extended-bindings))

(defrules %qfeat ()
  ((_ feat-slot member-slot arg ...)
   ((.@ (.@ FullRtWorkerFeatures. feat-slot) member-slot) arg ...)))

(def *quiescent-post-turn-inflight* (make-atomic-fxbox 0))
(def +quiescent-excision-chunk-cap+ 64)

(def (%trim-leading-nl-str (s : :string))
  (let ((n (string-length s)))
    (let lp ((i 0))
      (if (and (fx< i n)
               (let ((c (string-ref s i)))
                 (or (char=? c #\newline) (char=? c #\return))))
        (lp (fx+ i 1))
        (if (fx= i 0) s (substring s i n))))))

(def (%list-lcp-len xs ys)
  (let lp ((a xs) (b ys) (k 0))
    (if (or (null? a) (null? b) (not (fx= (:- (car a) :fixnum) (:- (car b) :fixnum))))
      k
      (lp (cdr a) (cdr b) (fx+ k 1)))))

(def (%take-first-n xs (n : :fixnum))
  (let lp ((cur xs) (k n) (acc '()))
    (if (or (fx<= k 0) (null? cur))
      (reverse acc)
      (lp (cdr cur) (fx- k 1) (cons (car cur) acc)))))

(def (%drop-first-n xs (n : :fixnum))
  (let lp ((cur xs) (k n))
    (if (or (fx<= k 0) (null? cur))
      cur
      (lp (cdr cur) (fx- k 1)))))

(def (%list-slice->s32 vec-xs (start : :fixnum) (len : :fixnum)) => :s32vector
  (let ((v (make-s32vector len 0)))
    (let lp ((xs (%drop-first-n vec-xs start)) (i 0))
      (when (and (fx< i len) (pair? xs))
        (s32vector-set! v i (:- (car xs) :fixnum))
        (lp (cdr xs) (fx+ i 1))))
    v))

;; Execute preemptible chunked post-turn thought-KV excision outside turn blocking.
(def (%run-quiescent-think-excision!
       (st : full-rt-worker-ctx) rt prog (slot : :fixnum)
       (turns-str : :string) (pos-before : :fixnum)
       (think-toks : :fixnum) ans-pcs-rev (think-val : :boolean)
       active-turns-box kv-gen-box (target-gen : :fixnum)) => :void
  (let ((idle? (lambda ()
                 (and (fx= (atomic-fxbox-ref active-turns-box (memory-order acquire)) 0)
                      (fx= (atomic-fxbox-ref kv-gen-box (memory-order acquire)) target-gen)
                      (eq? (full-rt-worker-ctx-rt st) rt)
                      (fx= (full-rt-worker-ctx-active-slot st) slot)))))
    (when (and (idle?) (pair? ans-pcs-rev) (fx> think-toks 0) (not (gpu-prog-has-recurrent? prog)))
      (let* ((raw-ans (apply string-append (reverse ans-pcs-rev)))
             (ans-txt (%trim-leading-nl-str raw-ans)))
        (when (fx>= (string-length ans-txt) 16)
          ;; CPU-only model-agnostic clean OpenAI assistant continuation tokenization
          ;; runs completely OUTSIDE the Worker turn gate (`mu`).
          (let* ((base-wire (if (and (fx> (string-length turns-str) 0)
                                     (fx= (char->integer (string-ref turns-str 0)) 1))
                              turns-str
                              (string-append (string (integer->char 1)) "user" (string (integer->char 2)) turns-str)))
                 (w-a   (string-append base-wire (string (integer->char 1)) "assistant" (string (integer->char 2)) ans-txt))
                 (w-b   (string-append w-a (string (integer->char 1)) "user" (string (integer->char 2)) "?"))
                 (ids-a (model-session-encode-chat-tokens rt w-a think-val))
                 (ids-b (model-session-encode-chat-tokens rt w-b think-val))
                 (clen  (%list-lcp-len ids-a ids-b))
                 (clean (%take-first-n ids-a clen))
                 (mseq  (:- (gpu-prog-max-seq prog) :fixnum)))
            (when (and (idle?) (fx> clen 0))
              (let ((t0 (full-rt-slot-now-us))
                    (excise-base -1)
                    (delta-toks '())
                    (ans-toks 0)
                    (done 0))
                ;; Chunk-0 setup + first chunk under `mu` strictly when idle.
                (let lp ()
                  (when (and (idle?) (or (fx< excise-base 0) (fx< done ans-toks)))
                    (let ((cont?
                           (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
                             (if (not (idle?))
                               #f
                               (begin
                                 (when (fx< excise-base 0)
                                   (let* ((live-len  (full-rt-worker-ctx-live-kv-len st))
                                          (live-toks (if (fx> live-len 0)
                                                       (reverse (full-rt-worker-ctx-live-kv-rev st))
                                                       '()))
                                          (base      (%list-lcp-len live-toks clean))
                                          (d-toks    (%drop-first-n clean base))
                                          (d-len     (length d-toks))
                                          (swa-sl    (full-rt-prog-swa-ring-slack prog))
                                          (rb-len    (fxmax 0 (fx- live-len base))))
                                     (if (and (fx> base 0)
                                              (fx<= base live-len)
                                              (quiescent-think-excision-admissible?
                                                (and (gpu-prog-has-recurrent? prog) #t)
                                                think-toks d-len
                                                (atomic-fxbox-ref active-turns-box (memory-order acquire))
                                                base mseq
                                                (fx= (full-rt-worker-ctx-active-slot st) slot)
                                                (fx= (atomic-fxbox-ref kv-gen-box (memory-order acquire)) target-gen)
                                                swa-slack: swa-sl
                                                rollback-len: rb-len))
                                       (begin
                                         (set! excise-base base)
                                         (set! delta-toks d-toks)
                                         (set! ans-toks d-len)
                                         (gpu-prog-set-pos! prog base)
                                         (full-rt-wave-session-rollback-dflash! prog base)
                                         (let ((trim-k (fxmax 0 (fx- live-len base))))
                                           (set! (full-rt-worker-ctx-live-kv-rev st)
                                                 (%drop-first-n (full-rt-worker-ctx-live-kv-rev st) trim-k))
                                           (set! (full-rt-worker-ctx-live-kv-len st) base)))
                                       (set! excise-base -2))))
                                 (if (or (fx< excise-base 0) (fx>= done ans-toks))
                                   #f
                                   (let* ((act-n (atomic-fxbox-ref active-turns-box (memory-order acquire)))
                                          (nxt   (quiescent-excision-next-done
                                                   done ans-toks +quiescent-excision-chunk-cap+ act-n))
                                          (step  (fx- nxt done)))
                                     (if (fx<= step 0)
                                       #f
                                       (let* ((s32 (:- (%list-slice->s32 delta-toks done step) :s32vector))
                                              (tot (fx+ excise-base ans-toks))
                                              (dfh (full-rt-wave-session-dflash-post-chunk-hook prog))
                                              (dfw (full-rt-wave-session-dflash-post-chunk-window prog))
                                              (rc  (parameterize ((current-oopp-post-chunk-hook dfh)
                                                                  (current-oopp-post-chunk-tail-window dfw))
                                                     (model-session-prefill-delta! rt s32 tot))))
                                         (if (fx<= (:- rc :fixnum) 0)
                                           #f
                                           (begin
                                             (let cp ((i 0)
                                                      (rev (full-rt-worker-ctx-live-kv-rev st)))
                                               (if (fx>= i step)
                                                 (begin
                                                   (set! (full-rt-worker-ctx-live-kv-rev st) rev)
                                                   (set! (full-rt-worker-ctx-live-kv-len st) (fx+ excise-base nxt)))
                                                 (cp (fx+ i 1) (cons (s32vector-ref s32 i) rev))))
                                             (set! done nxt)
                                             (let ((more? (and (idle?) (fx< done ans-toks))))
                                               (when (not more?)
                                                 (full-rt-wave-session-sync-dflash-prefill! prog excise-base))
                                               more?))))))))))))
                      (when cont? (lp)))))
                (when (and (fx>= excise-base 0) (fx> done 0))
                  (let ((ms (quotient (max 0 (- (full-rt-slot-now-us) t0)) 1000))
                        (ep (host-console-error-port)))
                    (display (string-append "[quiescent-excise] slot=" (number->string slot)
                                            " base=" (number->string excise-base)
                                            " think=" (number->string think-toks)
                                            " prefilled=" (number->string done) "/" (number->string ans-toks)
                                            " ms=" (number->string ms) "\n")
                             ep)
                    (force-output ep))))))))))
  (void))

;; Spawn a single-flight SRFI-230 non-blocking background quiescent post-turn Actor
;; strictly AFTER the Worker turn gate (`mu`) has been released.
(def (full-rt-spawn-quiescent-post-turn!
       (st : full-rt-worker-ctx)
       (job : :vector)
       silence-ctrl active-turns-box kv-gen-box step-fn) => :void
  (when (and (fx= (atomic-fxbox-ref active-turns-box (memory-order acquire)) 0)
             (fx= (atomic-fxbox-compare-and-swap! *quiescent-post-turn-inflight* 0 1 (memory-order acquire-release)) 0))
    (host-thread-spawn/name 'full-rt-quiescent-post-turn
      (lambda ()
        (try
          (let* ((rt         (vector-ref job 0))
                 (prog       (vector-ref job 1))
                 (slot       (:- (vector-ref job 2) :fixnum))
                 (slot-pid   (vector-ref job 3))
                 (gguf       (vector-ref job 4))
                 (turns-str  (:- (vector-ref job 5) :string))
                 (pos-before (:- (vector-ref job 6) :fixnum))
                 (think-toks (:- (vector-ref job 7) :fixnum))
                 (ans-pcs    (vector-ref job 8))
                 (target-gen (:- (vector-ref job 9) :fixnum))
                 (think-val  (and (fx> (vector-length job) 10) (vector-ref job 10) #t))
                 (idle?      (lambda ()
                               (and (fx= (atomic-fxbox-ref active-turns-box (memory-order acquire)) 0)
                                    (fx= (atomic-fxbox-ref kv-gen-box (memory-order acquire)) target-gen)
                                    (eq? (full-rt-worker-ctx-rt st) rt)
                                    (fx= (full-rt-worker-ctx-active-slot st) slot))))
                 (yielded?   (lambda () (not (idle?)))))
            ;; 0. Non-blocking async strided cold-expert trim (`AFG-1/AFG-2`) FIRST (< 0.5 ms
            ;;    enqueue under calm pressure, immediate urgent sync relief under VM pressure)
            ;;    so back-to-back turns never starve cold-expert reclamation behind excision.
            (when (idle?)
              (step-fn "quiescent-cold-expert-trim"
                (lambda () (full-rt-worker-trigger-quiescent-cold-trim! prog 1))))
            ;; 1. Non-blocking async auxiliary-drafter preparation:
            ;;    CPU O(V) shortlist ranking runs completely OUTSIDE `mu`, and GPU attach
            ;;    acquires `mu` only when `active_turns == 0` with immediate preemption!
            (when (and (idle?) (not (full-rt-wave-session-dflash-stats prog)))
              (step-fn "quiescent-dflash-async" (lambda ()
                (let-values (((qplan qdfp)
                              (full-rt-resolve-and-publish-slot-module-plan!
                                rt (pre-wired-expert-slab-driver-for-prog prog) slot-pid gguf)))
                  (when (quiescent-cold-stream-dflash-attach-admissible?
                          (atomic-fxbox-ref active-turns-box (memory-order acquire))
                          (and (full-rt-wave-session-dflash-stats prog) #t)
                          (eq? (idwr-plan-aux-drafter-kind qplan) 'dflash-speculation)
                          (and qdfp #t))
                    (full-rt-wave-session-prestage-dflash-shortlist-async! prog rt slot-pid)
                    (when (idle?)
                      (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
                        (when (and (idle?) (not (full-rt-wave-session-dflash-stats prog)))
                          (full-rt-wave-session-ensure-dflash!
                            prog (make-metal-tape-encoder prog) qdfp rt slot-pid #f
                            should-yield?: yielded?
                            c4-opt: (full-rt-worker-ctx-c4-stack st))))))))))
            ;; 2. Preemptible chunked post-turn thought-KV excision (zero Turn N+1 stall!).
            (when (idle?)
              (step-fn "quiescent-think-excision" (lambda ()
                (%run-quiescent-think-excision!
                  st rt prog slot turns-str pos-before think-toks ans-pcs think-val
                  active-turns-box kv-gen-box target-gen))))
            ;; 3. Lightweight quiescent residency maintenance under `mu` strictly when idle.
            (when (idle?)
              (with-completion-fifo-gate (full-rt-worker-ctx-mu st)
                (when (idle?)
                  (%qfeat idwr-natural-fork maybe-preload-quiescent!)
                  (let-values (((swp prs) (full-rt-live-swap-pressure)))
                    (let ((af (full-rt-live-arena-floor-mb)))
                      (%qfeat idwr-span-stream upgrade-arena-locked! st 0 (full-rt-live-avail-ram-mb) af swp prs (full-rt-slot-skip-certified-super32? prog))
                      (let* ((pdrv-q (pre-wired-expert-slab-driver-for-prog prog))
                             (ap     (active-idwr-runtime-module-plan))
                             (qcap   (quiescent-post-turn-promote-cap
                                       (atomic-fxbox-ref active-turns-box (memory-order acquire))
                                       #t 4)))
                        (when (and pdrv-q
                                   (fx> qcap 0)
                                   (not (pre-wired-expert-slab-driver-inram-strided? pdrv-q))
                                   (and ap (idwr-plan-overram-quiescent-residency? ap))
                                   (wave-gov-quiescent-promote-admissible? #t 0 prs))
                          (parameterize ((current-silence-warm-yield?-fn yielded?))
                            (pre-wired-expert-slab-driver-quiescent-promote! pdrv-q qcap))))
                      (unless (or (pre-wired-expert-slab-driver-for-prog prog)
                                  (let ((c4 (full-rt-worker-ctx-c4-stack st))) (and (c4-rewriter-stack? c4) (c4-rewriter-stack-q4gpu-arena c4))))
                        (%qfeat idwr-span-stream resume-weight-wiring-locked! st
                               (lambda () (atomic-fxbox-ref active-turns-box (memory-order acquire)))
                               full-rt-live-avail-ram-mb af full-rt-live-swap-pressure)))
                    (%qfeat silence-warm close-post-turn-resume! silence-ctrl slot 0
                      (fxmax 0 (fx- (%qfeat silence-warm live-waiters silence-ctrl) 1))))))))
          (finally
            (atomic-fxbox-set! *quiescent-post-turn-inflight* 0 (memory-order release)))))))
  (void))
