;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: runtime/concurrency
;;; Feature:   ActorDirectForwardDispatchProtocol
;;;
;;; Hardware-Adaptive Persistent Native `spawn-actor` Request Dispatch Pool
;;; with 128B-Isolated Packed Lock-Free Admission, Strict 4-Step Drain-Before-Stop
;;; Shutdown, and Zero-Thread `DirectReplyPeer` Single-Hop Proxy Reply Forwarding
;;; (`formal contract`).
;;;
;;; Strictly 100% pure Gerbil/Gambit Scheme, ZERO C/FFI, ZERO condition variables,
;;; ZERO raw mutexes, ZERO hardcoded worker counts.

(import :std/interface
        :gerbil/runtime/thread
        :std/actor
        :std/actor/state
        :std/actor/interaction
        :std/error
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-plan/plan
        "./types.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-alive? host-thread-join!))

(export
  NativeActorDispatchPolicy.
  native-actor-dispatch-pool
  native-actor-dispatch-pool?
  direct-forward-target
  direct-forward-target?
  compute-adaptive-dispatch-workers
  resolve-adaptive-dispatch-workers
  local-actor-alive?
  start-native-actor-dispatch-pool!
  native-actor-dispatch-pool-closed?
  native-actor-dispatch-pool-inflight
  native-actor-dispatch-pool-worker-count
  native-actor-dispatch-pool-stats
  native-actor-dispatch-pool-submit-reply!
  native-actor-dispatch-pool-close!
  make-direct-forward-target-record
  direct-forward-invoke-callback!
  direct-forward-target-stats
  native-actor-direct-forward-reply!
  native-actor-direct-call
  native-actor-direct-call-async
  (struct-out runtime-actor-dispatch-pool-adapter)
  make-actor-dispatch-pool-iface)

;; ============================================================================
;; 1. POO Policy Prototype & Hardware-Adaptive Worker Cardinality
;; ============================================================================

(.def (NativeActorDispatchPolicy. self)
  namespace:       'runtime/concurrency/features/actor-dispatch-pool
  feature:         'actor-direct-forward-dispatch-protocol
  scheduler-tier:  'p-core-optimal
  max-workers-cap: 32
  heterogeneous?:  #f)

(force-object NativeActorDispatchPolicy.)

;; Pure hardware-adaptive worker sizing matching Lean 4 Section D laws:
;; strictly >= 1, bounded by `[1, max(1, max-cap)]`, antitone in pressure.
(def (compute-adaptive-dispatch-workers (pcores : :fixnum)
                                        (ecores : :fixnum)
                                        (pressure : :fixnum)
                                        (max-cap : :fixnum)
                                        (heterogeneous? : :boolean))
  => :fixnum
  (let* ((eff-cap (fxmax 1 max-cap))
         (eff-p   (fxmax 1 pcores))
         (eff-e   (fxmax 0 ecores))
         (acores  (if heterogeneous? (fxmax 1 (fx+ eff-p eff-e)) eff-p))
         (pscale  (cond
                   ((fx<= pressure 0) 4)
                   ((fx= pressure 1)  2)
                   (else              1)))
         (raw     (fxquotient (fx* acores pscale) 4)))
    (fxmax 1 (fxmin eff-cap raw))))

(def (resolve-adaptive-dispatch-workers policy: (pol : :t := NativeActorDispatchPolicy.))
  => :fixnum
  (let* ((hw      (probe-adaptive-actor-hardware))
         (max-cap (fxmax 1 (:- (.@ pol max-workers-cap) :fixnum)))
         (het?    (and (.@ pol heterogeneous?) #t)))
    (using (h hw :- adaptive-hardware-sample)
      (compute-adaptive-dispatch-workers
        h.pcores h.ecores h.pressure-level max-cap het?))))

(def (local-actor-alive? (pr : LocalActor)) => :boolean
  (host-thread-alive? (LocalActor-thread pr)))

(def (%expiry-epoch-sec (timeo : :real)) => :integer
  (+ (inexact->exact (truncate (+ (host-clock-now-s) (exact->inexact timeo)))) 1))

;; ============================================================================
;; 2. 128B-Isolated Persistent Native `spawn-actor` Dispatch Pool
;; ============================================================================

(defstruct dispatch-work-item
  ((envelope : :t)
   (thunk    : :procedure)
   (on-error : :t))
  final: #t)

;; Packed `admission-state`: bit 0 = closed (0/1), bits 1.. = in-flight count.
;; Each hot atomic word is separated by 16 filler slots (128B cache-line isolation).
(defstruct native-actor-dispatch-pool
  ((name          : :symbol)
   (actor-host    : :t)
   (workers       : :vector)
   (worker-count  : :fixnum)
   (drain-compl   : Completion)
   p0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 p12 p13 p14 p15
   (admission-state :- :fixnum)
   q0 q1 q2 q3 q4 q5 q6 q7 q8 q9 q10 q11 q12 q13 q14 q15
   (rr-cursor :- :fixnum)
   r0 r1 r2 r3 r4 r5 r6 r7 r8 r9 r10 r11 r12 r13 r14 r15
   (admitted-count        :- :fixnum)
   (settled-ok-count      :- :fixnum)
   (settled-err-count     :- :fixnum)
   (rejected-closed-count :- :fixnum)
   (reply-fault-count     :- :fixnum)
   (shutdown-fault-count  :- :fixnum))
  final: #t)

(def (%pool-inc-admitted! (p : native-actor-dispatch-pool)) => :void
  (let lp ()
    (let ((cur (:- (struct-atomic-ref native-actor-dispatch-pool p admitted-count relaxed) :fixnum)))
      (unless (fx= (:- (struct-atomic-cas! native-actor-dispatch-pool p admitted-count
                                           cur (fx+ cur 1) relaxed) :fixnum)
                   cur)
        (lp))))
  (void))

(def (%pool-inc-settled-ok! (p : native-actor-dispatch-pool)) => :void
  (let lp ()
    (let ((cur (:- (struct-atomic-ref native-actor-dispatch-pool p settled-ok-count relaxed) :fixnum)))
      (unless (fx= (:- (struct-atomic-cas! native-actor-dispatch-pool p settled-ok-count
                                           cur (fx+ cur 1) relaxed) :fixnum)
                   cur)
        (lp))))
  (void))

(def (%pool-inc-settled-err! (p : native-actor-dispatch-pool)) => :void
  (let lp ()
    (let ((cur (:- (struct-atomic-ref native-actor-dispatch-pool p settled-err-count relaxed) :fixnum)))
      (unless (fx= (:- (struct-atomic-cas! native-actor-dispatch-pool p settled-err-count
                                           cur (fx+ cur 1) relaxed) :fixnum)
                   cur)
        (lp))))
  (void))

(def (%pool-inc-rejected! (p : native-actor-dispatch-pool)) => :void
  (let lp ()
    (let ((cur (:- (struct-atomic-ref native-actor-dispatch-pool p rejected-closed-count relaxed) :fixnum)))
      (unless (fx= (:- (struct-atomic-cas! native-actor-dispatch-pool p rejected-closed-count
                                           cur (fx+ cur 1) relaxed) :fixnum)
                   cur)
        (lp))))
  (void))

(def (%pool-inc-reply-fault! (p : native-actor-dispatch-pool)) => :void
  (let lp ()
    (let ((cur (:- (struct-atomic-ref native-actor-dispatch-pool p reply-fault-count relaxed) :fixnum)))
      (unless (fx= (:- (struct-atomic-cas! native-actor-dispatch-pool p reply-fault-count
                                           cur (fx+ cur 1) relaxed) :fixnum)
                   cur)
        (lp))))
  (void))

(def (%pool-inc-shutdown-fault! (p : native-actor-dispatch-pool)) => :void
  (let lp ()
    (let ((cur (:- (struct-atomic-ref native-actor-dispatch-pool p shutdown-fault-count relaxed) :fixnum)))
      (unless (fx= (:- (struct-atomic-cas! native-actor-dispatch-pool p shutdown-fault-count
                                           cur (fx+ cur 1) relaxed) :fixnum)
                   cur)
        (lp))))
  (void))

(def (%pool-next-worker-idx! (p : native-actor-dispatch-pool) (n : :fixnum)) => :fixnum
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref native-actor-dispatch-pool p rr-cursor relaxed) :fixnum))
           (next (if (fx>= cur 536870911) 0 (fx+ cur 1))))
      (if (fx= (:- (struct-atomic-cas! native-actor-dispatch-pool p rr-cursor
                                       cur next relaxed) :fixnum)
               cur)
        (fxmodulo cur n)
        (lp)))))

;; Lock-free admission: fails closed immediately if bit 0 (closed) is set.
(def (%pool-try-admit! (p : native-actor-dispatch-pool)) => :boolean
  (let lp ()
    (let ((cur (:- (struct-atomic-ref native-actor-dispatch-pool p admission-state acquire) :fixnum)))
      (if (fx= (fxand cur 1) 1)
        (begin
          (%pool-inc-rejected! p)
          #f)
        (if (fx= (:- (struct-atomic-cas! native-actor-dispatch-pool p admission-state
                                         cur (fx+ cur 2) acquire-release) :fixnum)
                 cur)
          (begin
            (%pool-inc-admitted! p)
            #t)
          (lp))))))

;; Lock-free release: decrements in-flight by 1 (packed -2); if closing and
;; hitting 0 in-flight (packed == 1), wakes the Drain-Before-Stop closer.
(def (%pool-release-inflight! (p : native-actor-dispatch-pool)) => :void
  (using (pl p :- native-actor-dispatch-pool)
    (let lp ()
      (let* ((cur  (:- (struct-atomic-ref native-actor-dispatch-pool pl admission-state acquire) :fixnum))
             (next (fx- cur 2)))
        (if (fx= (:- (struct-atomic-cas! native-actor-dispatch-pool pl admission-state
                                         cur next acquire-release) :fixnum)
                 cur)
          (when (fx= next 1)
            (completion-try-post! pl.drain-compl #t))
          (lp)))))
  (void))

(def (%pool-execute-item! (p : native-actor-dispatch-pool) item) => :void
  (when (dispatch-work-item? item)
    (using (it item :- dispatch-work-item)
      (unwind-protect
        (let ((ok? #t)
              (res #f))
          (with-catch
            (lambda (e)
              (set! ok? #f)
              (set! res
                    (if (procedure? it.on-error)
                      (with-catch
                        (lambda (_e2) `((error . ,(error-message e))))
                        (lambda () (it.on-error e)))
                      `((error . ,(error-message e))))))
            (lambda ()
              (set! res (it.thunk))))
          (if ok?
            (%pool-inc-settled-ok! p)
            (%pool-inc-settled-err! p))
          (when it.envelope
            (with-catch
              (lambda (_e) (%pool-inc-reply-fault! p))
              (lambda () (send-reply! res it.envelope)))))
        (%pool-release-inflight! p))))
  (void))

(def (start-native-actor-dispatch-pool! (name : :symbol)
                                        actor-host: (ahost : :t := #f)
                                        workers: (workers-opt :? :fixnum := #f)
                                        policy: (pol : :t := NativeActorDispatchPolicy.))
  => native-actor-dispatch-pool
  (let* ((nw    (if workers-opt
                  (fxmax 1 (:- workers-opt :fixnum))
                  (resolve-adaptive-dispatch-workers policy: pol)))
         (wvec  (make-vector nw #f))
         (rdys  (make-vector nw #f))
         (pool  (make-native-actor-dispatch-pool
                  name ahost wvec nw (make-completion 'native-dispatch-pool-drain)
                  0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
                  0
                  0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
                  0
                  0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
                  0 0 0 0 0 0)))
    (let slp ((i 0))
      (when (fx< i nw)
        (let* ((rdy   (make-completion 'native-dispatch-worker-ready))
               (wname (list name 'dispatch-actor i))
               (th    (spawn-actor
                        (lambda ()
                          ;; Eager ActorState unlocks O(1) actor-thread-state-acquire
                          ;; and Gerbil runtime's 96-iteration actor spin-before-park.
                          (actor-local-state)
                          (let ((run-worker
                                 (lambda ()
                                   (completion-try-post! rdy #t)
                                   (let wlp ()
                                     (let ((msg (mailbox-take-deadline! #f)))
                                       (unless (eq? msg 'stop)
                                         (%pool-execute-item! pool msg)
                                         (let burst ()
                                           (let ((m2 (mailbox-take-nonblocking!)))
                                             (cond
                                              ((eq? m2 mailbox-empty) (wlp))
                                              ((eq? m2 'stop) (void))
                                              (else
                                               (%pool-execute-item! pool m2)
                                               (burst)))))))))))
                            (if ahost
                              (parameterize ((current-actor-host ahost)) (run-worker))
                              (run-worker))))
                        '() wname #f)))
          (vector-set! wvec i th)
          (vector-set! rdys i rdy))
        (slp (fx+ i 1))))
    (let wlp ((i 0))
      (when (fx< i nw)
        (completion-wait! (:- (vector-ref rdys i) Completion))
        (wlp (fx+ i 1))))
    pool))

(def (native-actor-dispatch-pool-closed? (p : native-actor-dispatch-pool)) => :boolean
  (fx= (fxand (:- (struct-atomic-ref native-actor-dispatch-pool p admission-state acquire) :fixnum) 1) 1))

(def (native-actor-dispatch-pool-inflight (p : native-actor-dispatch-pool)) => :fixnum
  (fxarithmetic-shift-right
    (:- (struct-atomic-ref native-actor-dispatch-pool p admission-state acquire) :fixnum)
    1))

(def (native-actor-dispatch-pool-stats (p : native-actor-dispatch-pool)) => :list
  (using (pl p :- native-actor-dispatch-pool)
    (let ((w (:- (struct-atomic-ref native-actor-dispatch-pool pl admission-state acquire) :fixnum)))
      `((workers . ,pl.worker-count)
        (closed . ,(fx= (fxand w 1) 1))
        (in-flight . ,(fxarithmetic-shift-right w 1))
        (admitted . ,(:- (struct-atomic-ref native-actor-dispatch-pool pl admitted-count acquire) :fixnum))
        (settled-ok . ,(:- (struct-atomic-ref native-actor-dispatch-pool pl settled-ok-count acquire) :fixnum))
        (settled-err . ,(:- (struct-atomic-ref native-actor-dispatch-pool pl settled-err-count acquire) :fixnum))
        (rejected-closed . ,(:- (struct-atomic-ref native-actor-dispatch-pool pl rejected-closed-count acquire) :fixnum))
        (reply-faults . ,(:- (struct-atomic-ref native-actor-dispatch-pool pl reply-fault-count acquire) :fixnum))
        (shutdown-faults . ,(:- (struct-atomic-ref native-actor-dispatch-pool pl shutdown-fault-count acquire) :fixnum))))))

;; Submit a request-reply thunk to a persistent native `spawn-actor` worker.
;; Returns `#t` if admitted, `#f` if the pool is already closed (fail-closed,
;; sending `closed-reply` immediately when `envelope` is provided).
(def (native-actor-dispatch-pool-submit-reply! (p : native-actor-dispatch-pool)
                                               envelope
                                               (thunk : :procedure)
                                               on-error: (on-error #f)
                                               closed-reply: (closed-reply '((error . dispatch-pool-closed))))
  => :boolean
  (using (pl p :- native-actor-dispatch-pool)
    (if (%pool-try-admit! pl)
      (let* ((idx  (%pool-next-worker-idx! pl pl.worker-count))
             (th   (vector-ref pl.workers idx))
             (item (make-dispatch-work-item envelope thunk on-error)))
        (thread-send-fast! th item)
        #t)
      (begin
        (when envelope
          (with-catch
            (lambda (_e) (%pool-inc-reply-fault! pl))
            (lambda () (send-reply! closed-reply envelope))))
        #f))))

;; Strict 4-step Drain-Before-Stop close protocol:
;;   1. Set `closed` bit atomically (reject all subsequent submits fail-closed).
;;   2. Await `drain-compl` while `in-flight > 0` (zero lost in-flight replies).
;;   3. Signal `'stop` via `thread-send-fast!` to all persistent workers.
;;   4. Join all persistent workers cleanly.
(def (native-actor-dispatch-pool-close! (p : native-actor-dispatch-pool)) => :void
  (using (pl p :- native-actor-dispatch-pool)
    (let lp ()
      (let ((cur (:- (struct-atomic-ref native-actor-dispatch-pool pl admission-state acquire) :fixnum)))
        (unless (fx= (fxand cur 1) 1)
          (let ((closed-word (fxior cur 1)))
            (if (fx= (:- (struct-atomic-cas! native-actor-dispatch-pool pl admission-state
                                             cur closed-word acquire-release) :fixnum)
                     cur)
              (begin
                (if (fx= (fxarithmetic-shift-right cur 1) 0)
                  (completion-try-post! pl.drain-compl #t)
                  (completion-wait! pl.drain-compl))
                (let slp ((i 0))
                  (when (fx< i pl.worker-count)
                    (with-catch
                      (lambda (_e) (%pool-inc-shutdown-fault! pl))
                      (lambda () (thread-send-fast! (vector-ref pl.workers i) 'stop)))
                    (slp (fx+ i 1))))
                (let jlp ((i 0))
                  (when (fx< i pl.worker-count)
                    (with-catch
                      (lambda (_e) (%pool-inc-shutdown-fault! pl))
                      (lambda () (host-thread-join! (vector-ref pl.workers i) 2.0)))
                    (jlp (fx+ i 1)))))
              (lp)))))))
  (void))

;; ============================================================================
;; 3. Zero-Thread `DirectReplyPeer` Single-Hop Proxy Reply Forwarding
;; ============================================================================

(def %direct-forward-seq-counter (make-atomic-fxbox 1))

(def (%next-direct-forward-seqno!) => :fixnum
  (let ((v (atomic-fxbox-fetch-add! %direct-forward-seq-counter 1 (memory-order relaxed))))
    (fxmax 1 (fxand v 536870911))))

(defstruct direct-forward-target
  ((orig-envelope  : :t)
   (actor-host     : :t)
   (expected-seqno : :fixnum)
   (transform-fn   : :t)
   (disconnect-fn  : :t)
   fp0 fp1 fp2 fp3 fp4 fp5 fp6 fp7 fp8 fp9 fp10 fp11 fp12 fp13 fp14 fp15
   (handled        :- :fixnum)
   (suppressed-dup :- :fixnum)
   (rejected-stale :- :fixnum)
   (reply-faults   :- :fixnum))
  final: #t)

(def (make-direct-forward-target-record orig-envelope
                                        (expected-seqno : :fixnum)
                                        actor-host: (ahost : :t := #f)
                                        transform: (transform-fn : :t := #f)
                                        on-disconnect: (disconnect-fn : :t := #f))
  => direct-forward-target
  (make-direct-forward-target
    orig-envelope ahost expected-seqno transform-fn disconnect-fn
    0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
    0 0 0 0))

(def (%fwd-inc-dup! (t : direct-forward-target)) => :void
  (let lp ()
    (let ((cur (:- (struct-atomic-ref direct-forward-target t suppressed-dup relaxed) :fixnum)))
      (unless (fx= (:- (struct-atomic-cas! direct-forward-target t suppressed-dup
                                           cur (fx+ cur 1) relaxed) :fixnum)
                   cur)
        (lp))))
  (void))

(def (%fwd-inc-stale! (t : direct-forward-target)) => :void
  (let lp ()
    (let ((cur (:- (struct-atomic-ref direct-forward-target t rejected-stale relaxed) :fixnum)))
      (unless (fx= (:- (struct-atomic-cas! direct-forward-target t rejected-stale
                                           cur (fx+ cur 1) relaxed) :fixnum)
                   cur)
        (lp))))
  (void))

(def (%fwd-inc-reply-fault! (t : direct-forward-target)) => :void
  (let lp ()
    (let ((cur (:- (struct-atomic-ref direct-forward-target t reply-faults relaxed) :fixnum)))
      (unless (fx= (:- (struct-atomic-cas! direct-forward-target t reply-faults
                                           cur (fx+ cur 1) relaxed) :fixnum)
                   cur)
        (lp))))
  (void))

;; Static zero-closure `DirectReplyPeer` callback executed inline inside the
;; downstream replying Actor thread: enforces seqno matching + exact-once CAS.
(def (%direct-forward-reply-cb (tgt : direct-forward-target) (seqno : :fixnum) msg) => :void
  (using (t tgt :- direct-forward-target)
    (if (not (fx= seqno t.expected-seqno))
      (%fwd-inc-stale! t)
      (if (fx= (:- (struct-atomic-cas! direct-forward-target t handled 0 1 acquire-release) :fixnum) 0)
        (let* ((out
                (if (%actor-peer-disconnected-reply? msg)
                  (if (procedure? t.disconnect-fn)
                    (with-catch
                      (lambda (_e) (%fwd-inc-reply-fault! t) msg)
                      (lambda () (t.disconnect-fn msg)))
                    msg)
                  (if (procedure? t.transform-fn)
                    (with-catch
                      (lambda (e) `((error . ,(error-message e))))
                      (lambda () (t.transform-fn msg)))
                    msg)))
               (send-it
                (lambda ()
                  (when t.orig-envelope
                    (with-catch
                      (lambda (_e) (%fwd-inc-reply-fault! t))
                      (lambda () (send-reply! out t.orig-envelope)))))))
          (if t.actor-host
            (parameterize ((current-actor-host t.actor-host)) (send-it))
            (send-it)))
        (%fwd-inc-dup! t))))
  (void))

(def (direct-forward-invoke-callback! (tgt : direct-forward-target) (seqno : :fixnum) msg) => :void
  (%direct-forward-reply-cb tgt seqno msg))

(def (direct-forward-target-stats (tgt : direct-forward-target)) => :list
  (using (t tgt :- direct-forward-target)
    `((expected-seqno . ,t.expected-seqno)
      (handled . ,(fx= (:- (struct-atomic-ref direct-forward-target t handled acquire) :fixnum) 1))
      (suppressed-dup . ,(:- (struct-atomic-ref direct-forward-target t suppressed-dup acquire) :fixnum))
      (rejected-stale . ,(:- (struct-atomic-ref direct-forward-target t rejected-stale acquire) :fixnum))
      (reply-faults . ,(:- (struct-atomic-ref direct-forward-target t reply-faults acquire) :fixnum)))))

;; Forward a single-hop request to an alive `LocalActor` with ZERO thread spawns
;; and ZERO intermediate dispatch-pool hops. Returns `#t` if forwarded directly,
;; `#f` if `target-peer` is remote (`Handle`) or terminated.
(def (native-actor-direct-forward-reply! (target-peer : Peer)
                                         msg
                                         (protocol : :string)
                                         orig-envelope
                                         timeout: (timeo : :real := 30.0)
                                         actor-host: (ahost : :t := #f)
                                         transform: (transform-fn : :t := #f)
                                         on-disconnect: (disconnect-fn : :t := #f))
  => :boolean
  (if (and (LocalActor? target-peer)
           (local-actor-alive? (:- target-peer LocalActor)))
    (let* ((la  (:- target-peer LocalActor))
           (seq (%next-direct-forward-seqno!))
           (tgt (make-direct-forward-target-record
                  orig-envelope seq
                  actor-host: ahost
                  transform: transform-fn
                  on-disconnect: disconnect-fn))
           (rp  (DirectReplyPeer %direct-forward-reply-cb tgt protocol seq))
           (env (Envelope source: rp
                          dest: la
                          message: msg
                          protocol: protocol
                          options: (Options expire: (%expiry-epoch-sec timeo)
                                            continue: (ReplyOption seqno: seq)))))
      (thread-send-fast! (LocalActor-thread la) env)
      #t)
    #f))

;; ============================================================================
;; 4. Zero-Thread Static `DirectReplyPeer` + `Completion` Direct Actor Call
;; ============================================================================

(def %direct-call-timeout-sentinel '#(native-direct-call-timeout))

(def (%direct-call-completion-cb (compl : Completion) _seqno msg) => :void
  (completion-try-post! compl msg)
  (void))

;; Zero-thread async direct call (`formal contract`): alive `LocalActor` receives
;; an `Envelope` whose `source` is a static zero-closure `DirectReplyPeer` bound
;; to a lock-free `Completion` via `thread-send-fast!` (0 caller-mailbox scan).
;; Remote `Handle` peers fall through transparently to `actor-call-async`.
(def (native-actor-direct-call-async (peer : Peer) msg (protocol : :string)
                                     timeout: (timeo : :real := 30.0))
  => Completion
  (if (LocalActor? peer)
    (let ((la (:- peer LocalActor)))
      (unless (local-actor-alive? la)
        (error "local actor terminated before direct call" protocol))
      (let* ((seq   (%next-direct-forward-seqno!))
             (compl (make-completion 'native-actor-direct-call))
             (rp    (DirectReplyPeer %direct-call-completion-cb compl protocol seq))
             (env   (Envelope source: rp
                              dest: la
                              message: msg
                              protocol: protocol
                              options: (Options expire: (%expiry-epoch-sec timeo)
                                                continue: (ReplyOption seqno: seq)))))
        (thread-send-fast! (LocalActor-thread la) env)
        compl))
    (actor-call-async peer msg protocol timeout: timeo)))

(def (%direct-call-deadline-fl (timeo : :real)) => :flonum
  (:- (+ (exact->inexact (host-clock-now-s)) (exact->inexact timeo)) :flonum))

;; Zero-thread synchronous direct call (`formal contract`) bypassing caller-mailbox
;; scanning via `%completion-wait-deadline!` (32-iter actor spin-before-park).
(def (native-actor-direct-call (peer : Peer) msg (protocol : :string)
                               timeout: (timeo : :real := 30.0))
  (if (LocalActor? peer)
    (let* ((compl (native-actor-direct-call-async peer msg protocol timeout: timeo))
           (res   (%completion-wait-deadline! compl (%direct-call-deadline-fl timeo) %direct-call-timeout-sentinel)))
      (when (eq? res %direct-call-timeout-sentinel)
        (completion-try-abandon! compl)
        (error "native actor direct call timed out" protocol timeo))
      res)
    (actor-call peer msg protocol timeout: timeo)))

(def (%actor-peer-disconnected-reply? msg) => :boolean
  (and (pair? msg) (eq? (car msg) '__kont_peer_disconnected) (pair? (cdr msg))))

(defstruct runtime-actor-dispatch-pool-adapter () final: #t)

(defmethod {compute-workers runtime-actor-dispatch-pool-adapter}
  (lambda (_self pcores ecores pressure max-cap heterogeneous?)
    (compute-adaptive-dispatch-workers pcores ecores pressure max-cap heterogeneous?)))

(defmethod {resolve-workers runtime-actor-dispatch-pool-adapter}
  (lambda (_self)
    (resolve-adaptive-dispatch-workers)))

(defmethod {start-pool! runtime-actor-dispatch-pool-adapter}
  (lambda (_self name workers-opt)
    (start-native-actor-dispatch-pool! name workers: workers-opt)))

(defmethod {pool-closed? runtime-actor-dispatch-pool-adapter}
  (lambda (_self pool)
    (native-actor-dispatch-pool-closed? pool)))

(defmethod {pool-inflight runtime-actor-dispatch-pool-adapter}
  (lambda (_self pool)
    (native-actor-dispatch-pool-inflight pool)))

(defmethod {pool-worker-count runtime-actor-dispatch-pool-adapter}
  (lambda (_self pool)
    (native-actor-dispatch-pool-worker-count pool)))

(defmethod {pool-stats runtime-actor-dispatch-pool-adapter}
  (lambda (_self pool)
    (native-actor-dispatch-pool-stats pool)))

(defmethod {pool-close! runtime-actor-dispatch-pool-adapter}
  (lambda (_self pool)
    (native-actor-dispatch-pool-close! pool)))

(defmethod {make-direct-forward-target runtime-actor-dispatch-pool-adapter}
  (lambda (_self orig-envelope expected-seqno)
    (make-direct-forward-target-record orig-envelope expected-seqno)))

(defmethod {direct-forward-invoke! runtime-actor-dispatch-pool-adapter}
  (lambda (_self tgt seqno msg)
    (direct-forward-invoke-callback! tgt seqno msg)))

(defmethod {direct-forward-stats runtime-actor-dispatch-pool-adapter}
  (lambda (_self tgt)
    (direct-forward-target-stats tgt)))

(def (make-actor-dispatch-pool-iface)
  (ActorDispatchPoolIface (make-runtime-actor-dispatch-pool-adapter)))
