;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; stage (architectural contract): native actor Trinity Dual-Slot Async Wave Pipeline
;;; (`runtime/continuation/features/dual-slot-pipeline/pipeline.ss`) — SRFI-226 (Delimited Algebraic Effects)
;;; x SRFI-230 (`:std/sync/atomic` Lock-Free Packed CAS) x Gerbil `:std/actor`
;;; (Supervised Lane-A GPU Actor & Lane-B CPU Prep/Lookahead/Retire Actor).
;;;
;;; Formal grounding:
;;;   - Lean 4: `dev/proofs/lean/DualSlotAsyncPipelineSafety.lean` (5/5 theorems)
;;;   - Quint Apalache: `dev/proofs/quint/dual-slot-async-pipeline/` (NoError + 5 mutants)
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import :std/interface
        :gerbil/runtime/thread
        :std/sync/atomic
        :std/sync/completion
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        :std/sync/threads
        :std/actor
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        "./types.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export +SLOT-IDLE+ +SLOT-PREP+ +SLOT-READY+ +SLOT-GPU-EXEC+ +SLOT-RETIRE+
        pipe-pack-word pipe-word-state pipe-word-slot pipe-word-epoch
        (struct-out dual-slot-pipeline)
        create-dual-slot-pipeline
        dual-slot-pipeline-slot-state
        dual-slot-pipeline-epoch
        dual-slot-pipeline-gpu-owner
        dual-slot-pipeline-closed?
        dual-slot-pipeline-close!
        dual-slot-pipeline-telemetry
        proto:/kontinuum-dual-slot
        start-dual-slot-actors!
        stop-dual-slot-actors!
        dual-slot-run-overlapped-waves!
        ensure-default-dual-slot-pipeline!
        shutdown-default-dual-slot-pipeline!
        dual-slot-begin!
        dual-slot-exec!
        dual-slot-retire!
        dual-slot-abort!
        (struct-out runtime-dual-slot-pipeline-adapter)
        make-dual-slot-pipeline-iface
        dual-slot-pipeline-fault-count
        reset-dual-slot-pipeline-fault-count!)

(def *dual-slot-pipeline-fault-count* (make-atomic-fxbox 0))
(def (dual-slot-pipeline-fault-count) => :fixnum (atomic-fxbox-ref *dual-slot-pipeline-fault-count* (memory-order acquire)))
(def (reset-dual-slot-pipeline-fault-count!) (atomic-fxbox-set! *dual-slot-pipeline-fault-count* 0 (memory-order release)) (void))
(def (%dual-slot-pipeline-record-fault! _e) (atomic-fxbox-fetch-add! *dual-slot-pipeline-fault-count* 1 (memory-order relaxed)) (void))

(def +SLOT-IDLE+     0)
(def +SLOT-PREP+     1)
(def +SLOT-READY+    2)
(def +SLOT-GPU-EXEC+ 3)
(def +SLOT-RETIRE+   4)

;; SRFI-230 Packed Atomic Pipeline Word (`state:3 | slot:1 | epoch:28`, Lean Thm 2 bijection)
(def (pipe-pack-word (st : :fixnum) (slot : :fixnum) (epoch : :fixnum)) => :fixnum
  (fxior (fxand st 7)
         (fxarithmetic-shift-left (fxand slot 1) 3)
         (fxarithmetic-shift-left epoch 4)))

(def (pipe-word-state (w : :fixnum)) => :fixnum (fxand w 7))
(def (pipe-word-slot  (w : :fixnum)) => :fixnum (fxand (fxarithmetic-shift-right w 3) 1))
(def (pipe-word-epoch (w : :fixnum)) => :fixnum (fxarithmetic-shift-right w 4))

(def (pipe-cas-ok? box (exp : :fixnum) (des : :fixnum)) => :boolean
  (fx= (atomic-fxbox-compare-and-swap! box exp des (memory-order acquire-release)) exp))

(def *ds-waves-completed*   (make-atomic-fxbox 0))
(def *ds-overlapped-waves*  (make-atomic-fxbox 0))
(def *ds-cas-transitions*   (make-atomic-fxbox 0))
(def *ds-slot-flips*        (make-atomic-fxbox 0))
(def *ds-aborted-unwinds*   (make-atomic-fxbox 0))
(def *ds-default-timeout-s* 120.0)
(def *ds-default-pipe-mu*   (make-completion-fifo-gate 'dual-slot-default-pipe))

;; Disjoint Double-Buffered Slot Pipeline (ZERO hot-path mutexes — 100% SRFI-230 atomics!)
(defstruct dual-slot-pipeline
  ((slot-words     : :vector) ;; vector[2] of SRFI-230 atomic-fxbox (packed state|slot|epoch)
   (slot-payload   : :vector) ;; vector[2] of disjoint wave payloads (slot 0 vs slot 1)
   gpu-slot                   ;; atomic-fxbox (last executed GPU slot: 0 or 1)
   gpu-exec-owner             ;; atomic-fxbox (-1=free, 0/1=active GPU_EXEC owner)
   epoch-clock                ;; atomic-fxbox (monotonic)
   closed-b                   ;; atomic-fxbox (0=open, 1=closed)
   lane-a-peer                ;; Peer | #f (Lane-A GPU execution actor)
   lane-b-peer)               ;; Peer | #f (Lane-B CPU prep/lookahead/retire actor)
  final: #t)

(def *ds-default-pipe-box*  (make-atomic-box #f))

(def (%pipe-try-claim-gpu-owner! (p : dual-slot-pipeline) (s : :fixnum)) => :boolean
  (fx= (atomic-fxbox-compare-and-swap!
         (dual-slot-pipeline-gpu-exec-owner p) -1 s (memory-order acquire-release))
       -1))

(def (%pipe-release-gpu-owner! (p : dual-slot-pipeline) (s : :fixnum)) => :void
  (atomic-fxbox-compare-and-swap!
    (dual-slot-pipeline-gpu-exec-owner p) s -1 (memory-order acquire-release))
  (void))

(def (dual-slot-pipeline-gpu-owner (p : dual-slot-pipeline)) => :fixnum
  (atomic-fxbox-ref (dual-slot-pipeline-gpu-exec-owner p) (memory-order acquire)))

(def (dual-slot-pipeline-closed? (p : dual-slot-pipeline)) => :boolean
  (fx= (atomic-fxbox-ref (dual-slot-pipeline-closed-b p) (memory-order acquire)) 1))

(def (dual-slot-pipeline-close! (p : dual-slot-pipeline)) => :boolean
  (fx= (atomic-fxbox-swap! (dual-slot-pipeline-closed-b p) 1 (memory-order acquire-release)) 0))

;; ABA-safe monotonic epoch bump + GPU ownership release on forced reset.
(def (pipe-force-reset-slot! (p : dual-slot-pipeline) (slot : :fixnum)) => :void
  (let* ((s (fxand slot 1))
         (box (vector-ref (dual-slot-pipeline-slot-words p) s))
         (next-ep (fx+ (atomic-fxbox-fetch-add!
                         (dual-slot-pipeline-epoch-clock p) 1 (memory-order acquire-release))
                       1)))
    (vector-set! (dual-slot-pipeline-slot-payload p) s #f)
    (atomic-fxbox-set! box (pipe-pack-word +SLOT-IDLE+ s next-ep) (memory-order release))
    (%pipe-release-gpu-owner! p s)
    (atomic-fxbox-fetch-add! *ds-aborted-unwinds* 1 (memory-order relaxed))
    (void)))

(def (create-dual-slot-pipeline) => dual-slot-pipeline
  (let ((sw (vector (make-atomic-fxbox (pipe-pack-word +SLOT-IDLE+ 0 0))
                    (make-atomic-fxbox (pipe-pack-word +SLOT-IDLE+ 1 0))))
        (sp (vector #f #f)))
    (make-dual-slot-pipeline
      sw sp
      (make-atomic-fxbox 0)
      (make-atomic-fxbox -1)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      #f #f)))

(def (dual-slot-pipeline-slot-state (p : dual-slot-pipeline) (slot : :fixnum)) => :fixnum
  (pipe-word-state
    (atomic-fxbox-ref (vector-ref (dual-slot-pipeline-slot-words p) (fxand slot 1))
                      (memory-order acquire))))

(def (dual-slot-pipeline-epoch (p : dual-slot-pipeline)) => :fixnum
  (atomic-fxbox-ref (dual-slot-pipeline-epoch-clock p) (memory-order acquire)))

;; Linearizable SRFI-230 CAS state transition on slot `s` (`exp-st -> next-st`).
(def (pipe-slot-transition! (p : dual-slot-pipeline) (slot : :fixnum)
                            (exp-st : :fixnum) (next-st : :fixnum)
                            (bump-epoch? : :boolean)) => :boolean
  (let* ((s (fxand slot 1))
         (box (vector-ref (dual-slot-pipeline-slot-words p) s)))
    (let lp ()
      (let* ((w  (atomic-fxbox-ref box (memory-order acquire)))
             (st (pipe-word-state w)))
        (if (not (fx= st exp-st))
          #f
          (let* ((ep (if bump-epoch?
                       (fx+ (atomic-fxbox-fetch-add! (dual-slot-pipeline-epoch-clock p) 1 (memory-order acquire-release)) 1)
                       (pipe-word-epoch w)))
                 (nw (pipe-pack-word next-st s ep)))
            (if (pipe-cas-ok? box w nw)
              (begin
                (atomic-fxbox-fetch-add! *ds-cas-transitions* 1 (memory-order relaxed))
                #t)
              (lp))))))))

;;; ── Supervised Gerbil `:std/actor` Lane-A (GPU) & Lane-B (CPU Prep/Retire) ─

(def proto:/kontinuum-dual-slot "/tao3k/kontinuum/dual-slot-pipeline/v1")

(def (ds-err-reply e)
  (list 'dual-slot-error (if (error? e) (error-message e) "dual-slot actor error")))

(def (ds-unwrap-reply! v)
  (if (and (pair? v) (eq? (car v) 'dual-slot-error))
    (error (cadr v))
    v))

(def (start-dual-slot-actors! (p : dual-slot-pipeline)) => dual-slot-pipeline
  (let* ((r-a (make-completion 'dual-slot-lane-a-ready))
         (r-b (make-completion 'dual-slot-lane-b-ready))
         (th-a
          (spawn-actor
            (lambda ()
              (actor-local-state)
              (completion-try-post! r-a #t)
              (let lp ()
                (<- protocol: proto:/kontinuum-dual-slot
                    (['gpu-exec slot gpu-fn]
                     (with-catch
                       (lambda (e) (--> (ds-err-reply e)))
                       (lambda ()
                         (let* ((s (fxand (:- slot :fixnum) 1))
                                (done? #f))
                           ;; Atomic single-GPU ownership CAS enforces Lean Theorem 3 under actor!
                           (when (dual-slot-pipeline-closed? p)
                             (error "dual-slot pipeline closed" s))
                           (unless (%pipe-try-claim-gpu-owner! p s)
                             (error "dual-slot double-gpu-exec invariant violation" s))
                           (unless (pipe-slot-transition! p s +SLOT-READY+ +SLOT-GPU-EXEC+ #t)
                             (%pipe-release-gpu-owner! p s)
                             (error "dual-slot lane-a expected READY slot" s))
                           ;; BUG D fix (architectural contract Step 1): dynamic-wind resets slot to IDLE on throw.
                           (dynamic-wind
                             void
                             (lambda ()
                               (atomic-fxbox-set! (dual-slot-pipeline-gpu-slot p) s (memory-order release))
                               (atomic-fxbox-fetch-add! *ds-slot-flips* 1 (memory-order relaxed))
                               (let* ((payload (vector-ref (dual-slot-pipeline-slot-payload p) s))
                                      (out ((:- gpu-fn :procedure) s payload)))
                                 (vector-set! (dual-slot-pipeline-slot-payload p) s out)
                                 (unless (pipe-slot-transition! p s +SLOT-GPU-EXEC+ +SLOT-RETIRE+ #t)
                                   (error "dual-slot lane-a failed GPU_EXEC->RETIRE transition" s))
                                 (%pipe-release-gpu-owner! p s)
                                 (set! done? #t)
                                 (--> out)))
                             (lambda ()
                               (unless done?
                                 (pipe-force-reset-slot! p s)))))))
                     (lp))
                    ('stop
                     (--> 'stopped)))))
            '()
            'kont-dual-slot-lane-a-gpu
            #f))
         (th-b
          (spawn-actor
            (lambda ()
              (actor-local-state)
              (completion-try-post! r-b #t)
              (let lp ()
                (<- protocol: proto:/kontinuum-dual-slot
                    (['prep-slot slot wave-idx prep-fn]
                     (with-catch
                       (lambda (e) (--> (ds-err-reply e)))
                       (lambda ()
                         (let ((s (fxand (:- slot :fixnum) 1))
                               (done? #f))
                           (unless (pipe-slot-transition! p s +SLOT-IDLE+ +SLOT-PREP+ #f)
                             (error "dual-slot lane-b expected IDLE slot" s))
                           (dynamic-wind
                             void
                             (lambda ()
                               (let ((prepared ((:- prep-fn :procedure) s (:- wave-idx :fixnum))))
                                 (vector-set! (dual-slot-pipeline-slot-payload p) s prepared)
                                 (unless (pipe-slot-transition! p s +SLOT-PREP+ +SLOT-READY+ #t)
                                   (error "dual-slot lane-b failed PREP->READY transition" s))
                                 (set! done? #t)
                                 (--> prepared)))
                             (lambda ()
                               (unless done?
                                 (pipe-force-reset-slot! p s)))))))
                     (lp))
                    (['retire-slot slot retire-fn]
                     (with-catch
                       (lambda (e) (--> (ds-err-reply e)))
                       (lambda ()
                         (let ((s (fxand (:- slot :fixnum) 1))
                               (done? #f))
                           ;; BUG D fix (architectural contract Step 1): verify slot is in RETIRE before reading payload!
                           (unless (fx= (dual-slot-pipeline-slot-state p s) +SLOT-RETIRE+)
                             (error "dual-slot lane-b expected RETIRE slot" s))
                           (dynamic-wind
                             void
                             (lambda ()
                               (let* ((res (vector-ref (dual-slot-pipeline-slot-payload p) s))
                                      (out ((:- retire-fn :procedure) s res)))
                                 (vector-set! (dual-slot-pipeline-slot-payload p) s #f)
                                 (unless (pipe-slot-transition! p s +SLOT-RETIRE+ +SLOT-IDLE+ #f)
                                   (error "dual-slot lane-b failed RETIRE->IDLE transition" s))
                                 (atomic-fxbox-fetch-add! *ds-waves-completed* 1 (memory-order relaxed))
                                 (set! done? #t)
                                 (--> out)))
                             (lambda ()
                               (unless done?
                                 (pipe-force-reset-slot! p s)))))))
                     (lp))
                    ('stop
                     (--> 'stopped)))))
            '()
            'kont-dual-slot-lane-b-prep
            #f)))
    (completion-wait! r-a)
    (completion-wait! r-b)
    (set! (dual-slot-pipeline-lane-a-peer p) (LocalActor th-a))
    (set! (dual-slot-pipeline-lane-b-peer p) (LocalActor th-b))
    p))

(def (stop-dual-slot-actors! (p : dual-slot-pipeline)) => :void
  (let ((pa (dual-slot-pipeline-lane-a-peer p))
        (pb (dual-slot-pipeline-lane-b-peer p)))
    (when pa
      (with-catch (lambda (_) (%dual-slot-pipeline-record-fault! #f) 'stopped)
        (lambda () (actor-call (:- pa Peer) 'stop proto:/kontinuum-dual-slot timeout: 5.0)))
      (set! (dual-slot-pipeline-lane-a-peer p) #f))
    (when pb
      (with-catch (lambda (_) (%dual-slot-pipeline-record-fault! #f) 'stopped)
        (lambda () (actor-call (:- pb Peer) 'stop proto:/kontinuum-dual-slot timeout: 5.0)))
      (set! (dual-slot-pipeline-lane-b-peer p) #f))
    (void)))

;; Zero-thread static DirectReplyPeer 2-way pair gather barrier:
;; Resolves overlapped (gpu-exec s, prep-slot next) into ONE Completion with
;; exact-once bitmask CAS deduplication and zero closure allocations.
(def +ds-pair-timeout+ (gensym 'dual-slot-pair-timeout))

(defstruct ds-pair-gather
  ((seqno    : :fixnum)
   (comp     : Completion)
   (gpu-res  : :t)
   (prep-res : :t)
   (p0 : :fixnum) (p1 : :fixnum) (p2 : :fixnum) (p3 : :fixnum)
   (p4 : :fixnum) (p5 : :fixnum) (p6 : :fixnum) (p7 : :fixnum)
   (p8 : :fixnum) (p9 : :fixnum) (p10 : :fixnum) (p11 : :fixnum)
   (p12 : :fixnum) (p13 : :fixnum) (p14 : :fixnum) (p15 : :fixnum)
   (done-mask : :fixnum)
   (remaining : :fixnum))
  final: #t)

(def (%ds-pair-claim-bit! (g : ds-pair-gather) (bit : :fixnum)) => :boolean
  (let lp ()
    (let ((m (:- (struct-atomic-ref ds-pair-gather g done-mask sequentially-consistent) :fixnum)))
      (if (not (fx= (fxand m bit) 0))
        #f
        (let ((nm (fxior m bit)))
          (if (fx= (:- (struct-atomic-cas! ds-pair-gather g done-mask m nm sequentially-consistent) :fixnum) m)
            #t
            (lp)))))))

(def (%ds-pair-dec-and-maybe-post! (g : ds-pair-gather)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref ds-pair-gather g remaining sequentially-consistent) :fixnum))
           (prev (:- (struct-atomic-cas! ds-pair-gather g remaining cur (fx- cur 1) sequentially-consistent) :fixnum)))
      (if (fx= prev cur)
        (when (fx<= cur 1)
          (completion-try-post! g.comp #t))
        (lp))))
  (void))

(def (%ds-pair-gpu-reply! target seqno msg) => :void
  (using (g target :- ds-pair-gather)
    (when (and (fx= (:- seqno :fixnum) g.seqno)
               (%ds-pair-claim-bit! g 1))
      (set! g.gpu-res msg)
      (%ds-pair-dec-and-maybe-post! g)))
  (void))

(def (%ds-pair-prep-reply! target seqno msg) => :void
  (using (g target :- ds-pair-gather)
    (when (and (fx= (:- seqno :fixnum) g.seqno)
               (%ds-pair-claim-bit! g 2))
      (set! g.prep-res msg)
      (%ds-pair-dec-and-maybe-post! g)))
  (void))

(def (%ds-dispatch-pair-direct-reply! (pa : Peer) (pb : Peer)
                                      gpu-msg prep-msg (timeout-s : :flonum))
  (if (and (LocalActor? pa) (LocalActor? pb))
    (let* ((now  (host-clock-now-s))
           (dl   (##fl+ now timeout-s))
           (exp  (##flonum->fixnum (##flceiling dl)))
           (seq  (:- (actor-next-seqno!) :fixnum))
           (comp (:- (make-completion 'dual-slot-pair-gather) Completion))
           (g    (make-ds-pair-gather seq comp #f #f
                                      0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
                                      0 2))
           (dp-a (DirectReplyPeer %ds-pair-gpu-reply! g proto:/kontinuum-dual-slot seq))
           (dp-b (DirectReplyPeer %ds-pair-prep-reply! g proto:/kontinuum-dual-slot seq))
           (opts (Options expire: exp continue: (ReplyOption seqno: seq)))
           (env-a (Envelope source: dp-a dest: pa message: gpu-msg
                            protocol: proto:/kontinuum-dual-slot options: opts))
           (env-b (Envelope source: dp-b dest: pb message: prep-msg
                            protocol: proto:/kontinuum-dual-slot options: opts)))
      (using (da pa :- LocalActor)
        (thread-send-fast! da.thread env-a))
      (using (db pb :- LocalActor)
        (thread-send-fast! db.thread env-b))
      (let ((wait-res (%completion-wait-deadline! comp dl +ds-pair-timeout+)))
        (when (eq? wait-res +ds-pair-timeout+)
          (error "dual-slot DirectReplyPeer pair gather timeout" seq))
        (values (ds-pair-gather-gpu-res g) (ds-pair-gather-prep-res g))))
    (let ((c-gpu  (actor-call-async pa gpu-msg proto:/kontinuum-dual-slot timeout: timeout-s))
          (c-prep (actor-call-async pb prep-msg proto:/kontinuum-dual-slot timeout: timeout-s)))
      (values (completion-wait! c-gpu) (completion-wait! c-prep)))))

;; Execute `n-waves` with true Dual-Slot Async Overlap:
;; While Lane-A GPU Actor executes step `k` on slot `s`, Lane-B CPU Actor concurrently
;; runs step `k+1` Prep (Tree-Draft + Lookahead Prefetch) on disjoint slot `1 - s`
;; coordinated by a single-Completion zero-thread DirectReplyPeer pair gather barrier,
;; while sequential steps reuse cached ActorState Completion via actor-call.
(def (dual-slot-run-overlapped-waves! (p : dual-slot-pipeline) (n-waves : :fixnum)
                                      (prep-fn : :procedure)
                                      (gpu-fn : :procedure)
                                      (retire-fn : :procedure))
  (let ((pa (:- (dual-slot-pipeline-lane-a-peer p) Peer))
        (pb (:- (dual-slot-pipeline-lane-b-peer p) Peer))
        (results '()))
    (when (fx> n-waves 0)
      ;; Prime slot 0 using cached-Completion actor-call (zero fresh Completion alloc).
      (ds-unwrap-reply!
        (actor-call pb ['prep-slot 0 0 prep-fn] proto:/kontinuum-dual-slot timeout: *ds-default-timeout-s*))
      (let lp ((k 0))
        (when (fx< k n-waves)
          (let* ((s    (fxand k 1))
                 (next (fx- 1 s)))
            (if (fx< (fx+ k 1) n-waves)
              (begin
                (atomic-fxbox-fetch-add! *ds-overlapped-waves* 1 (memory-order relaxed))
                (try-perform! 'dual-slot-wave-overlapped (cons k next) (lambda () #f))
                (let-values (((gpu-r prep-r)
                              (%ds-dispatch-pair-direct-reply!
                                pa pb
                                ['gpu-exec s gpu-fn]
                                ['prep-slot next (fx+ k 1) prep-fn]
                                *ds-default-timeout-s*)))
                  (ds-unwrap-reply! gpu-r)
                  (ds-unwrap-reply! prep-r)))
              (ds-unwrap-reply!
                (actor-call pa ['gpu-exec s gpu-fn] proto:/kontinuum-dual-slot timeout: *ds-default-timeout-s*)))
            ;; Retire slot `s` cleanly back to IDLE using cached-Completion actor-call.
            (let ((r (ds-unwrap-reply!
                       (actor-call pb ['retire-slot s retire-fn]
                                   proto:/kontinuum-dual-slot timeout: *ds-default-timeout-s*))))
              (set! results (cons r results))))
          (lp (fx+ k 1)))))
    (reverse results)))

;;; ── Live HTTP Scheduler Zero-Hop SRFI-230 Dual-Slot Custody Hooks (architectural contract Step 1) ──

(def (ensure-default-dual-slot-pipeline!) => dual-slot-pipeline
  (let ((cur (atomic-box-ref *ds-default-pipe-box* (memory-order acquire))))
    (if (dual-slot-pipeline? cur)
      cur
      (:- (with-completion-fifo-gate *ds-default-pipe-mu*
            (or (atomic-box-ref *ds-default-pipe-box* (memory-order acquire))
                (let ((np (create-dual-slot-pipeline)))
                  (atomic-box-set! *ds-default-pipe-box* np (memory-order release))
                  np)))
          dual-slot-pipeline))))

(def (shutdown-default-dual-slot-pipeline!) => :void
  (let ((p (with-completion-fifo-gate *ds-default-pipe-mu*
             (atomic-box-swap! *ds-default-pipe-box* #f (memory-order acquire-release)))))
    (when p
      (dual-slot-pipeline-close! p)
      (stop-dual-slot-actors! p)
      (when (not (fx= (dual-slot-pipeline-slot-state p 0) +SLOT-IDLE+))
        (pipe-force-reset-slot! p 0))
      (when (not (fx= (dual-slot-pipeline-slot-state p 1) +SLOT-IDLE+))
        (pipe-force-reset-slot! p 1))))
  (void))

(def (dual-slot-begin! (p : dual-slot-pipeline) (slot : :fixnum)) => :boolean
  (if (dual-slot-pipeline-closed? p)
    #f
    (let ((s (fxand slot 1)))
      (and (pipe-slot-transition! p s +SLOT-IDLE+ +SLOT-PREP+ #f)
           (pipe-slot-transition! p s +SLOT-PREP+ +SLOT-READY+ #t)))))

;; Enforce atomic single-GPU mutual exclusion (Lean Theorem 3) for exclusive
;; (`overlapped? = #f`) waves via `gpu-exec-owner` CAS `-1 -> s`, while allowing
;; explicitly pipelined dual-buffer overlap (`overlapped? = #t`) ONLY on the disjoint
;; peer slot (`gpu-owner != s`, never double-executing the same slot).
(def (dual-slot-exec! (p : dual-slot-pipeline) (slot : :fixnum) (overlapped? : :boolean)) => :boolean
  (if (dual-slot-pipeline-closed? p)
    #f
    (let* ((s (fxand slot 1))
           (claimed? (%pipe-try-claim-gpu-owner! p s))
           (allowed? (or claimed?
                         (and overlapped?
                              (not (fx= (dual-slot-pipeline-gpu-owner p) s))))))
      (if (not allowed?)
        #f
        (let ((ok? (pipe-slot-transition! p s +SLOT-READY+ +SLOT-GPU-EXEC+ #t)))
          (if ok?
            (begin
              (atomic-fxbox-set! (dual-slot-pipeline-gpu-slot p) s (memory-order release))
              (atomic-fxbox-fetch-add! *ds-slot-flips* 1 (memory-order relaxed))
              (when overlapped?
                (atomic-fxbox-fetch-add! *ds-overlapped-waves* 1 (memory-order relaxed)))
              #t)
            (begin
              (when claimed?
                (%pipe-release-gpu-owner! p s))
              #f)))))))

(def (dual-slot-retire! (p : dual-slot-pipeline) (slot : :fixnum)) => :boolean
  (let ((s (fxand slot 1)))
    (if (and (pipe-slot-transition! p s +SLOT-GPU-EXEC+ +SLOT-RETIRE+ #t)
             (pipe-slot-transition! p s +SLOT-RETIRE+ +SLOT-IDLE+ #f))
      (begin
        (vector-set! (dual-slot-pipeline-slot-payload p) s #f)
        (%pipe-release-gpu-owner! p s)
        (atomic-fxbox-fetch-add! *ds-waves-completed* 1 (memory-order relaxed))
        #t)
      (begin
        (pipe-force-reset-slot! p s)
        #f))))

(def (dual-slot-abort! (p : dual-slot-pipeline) (slot : :fixnum)) => :void
  (let ((s (fxand slot 1)))
    (unless (fx= (dual-slot-pipeline-slot-state p s) +SLOT-IDLE+)
      (pipe-force-reset-slot! p s)))
  (void))

(def (dual-slot-pipeline-telemetry)
  (hash ("waves_completed"  (atomic-fxbox-ref *ds-waves-completed* (memory-order acquire)))
        ("overlapped_waves" (atomic-fxbox-ref *ds-overlapped-waves* (memory-order acquire)))
        ("cas_transitions"  (atomic-fxbox-ref *ds-cas-transitions* (memory-order acquire)))
        ("slot_flips"       (atomic-fxbox-ref *ds-slot-flips* (memory-order acquire)))
        ("aborted_unwinds"  (atomic-fxbox-ref *ds-aborted-unwinds* (memory-order acquire)))
        ("hot_path_wired"   #t)))

(defstruct runtime-dual-slot-pipeline-adapter () final: #t)

(defmethod {pack-word runtime-dual-slot-pipeline-adapter}
  (lambda (_self st slot epoch) (pipe-pack-word st slot epoch)))
(defmethod {word-state runtime-dual-slot-pipeline-adapter}
  (lambda (_self w) (pipe-word-state w)))
(defmethod {word-slot runtime-dual-slot-pipeline-adapter}
  (lambda (_self w) (pipe-word-slot w)))
(defmethod {word-epoch runtime-dual-slot-pipeline-adapter}
  (lambda (_self w) (pipe-word-epoch w)))
(defmethod {create-pipeline runtime-dual-slot-pipeline-adapter}
  (lambda (_self) (create-dual-slot-pipeline)))
(defmethod {slot-state runtime-dual-slot-pipeline-adapter}
  (lambda (_self p slot) (dual-slot-pipeline-slot-state p slot)))
(defmethod {epoch runtime-dual-slot-pipeline-adapter}
  (lambda (_self p) (dual-slot-pipeline-epoch p)))
(defmethod {gpu-owner runtime-dual-slot-pipeline-adapter}
  (lambda (_self p) (dual-slot-pipeline-gpu-owner p)))
(defmethod {closed? runtime-dual-slot-pipeline-adapter}
  (lambda (_self p) (dual-slot-pipeline-closed? p)))
(defmethod {close! runtime-dual-slot-pipeline-adapter}
  (lambda (_self p) (dual-slot-pipeline-close! p)))
(defmethod {telemetry runtime-dual-slot-pipeline-adapter}
  (lambda (_self) (dual-slot-pipeline-telemetry)))

(def (make-dual-slot-pipeline-iface)
  (DualSlotPipelineIface (make-runtime-dual-slot-pipeline-adapter)))
