;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh.PlasWavefrontActor
;;; Feature:   ActorFullServerConvergenceProtocol
;;;
;;; Pure-Scheme Pillar-Three Expert Affinity Sketch, Spatial Expert Coalescing,
;;; Temporal Gray-Code Sequencing, Hardware-Aware UCT Selection, Hardware-Adaptive
;;; Nursery Parallelism Policy (`ServerConvergencePolicy.`), Structured
;;; Nursery Delimited Epistemic Search, and Completion-Backed Burst-Draining
;;; Native `:std/actor` Wavefront Actor (`runtime/emmu-kv/features/plas-epistemic-wavefront/actor.ss`).
;;;
;;; Strictly 100% pure Gerbil/Gambit Scheme:
;;;   - Zero C/FFI, zero raw `spawn`/`spawn/name`, zero legacy `thread-receive`,
;;;     zero condition variables, zero raw mutexes, zero hardcoded worker counts.
;;;   - Native `(spawn-actor thunk '() name (make-detached-thread-group name))`
;;;     with eager `(actor-local-state)`, `(mailbox-take-deadline! #f)` +
;;;     `(mailbox-take-nonblocking!)` burst draining, wait-free `thread-send-fast!`,
;;;     per-call `Completion` reply isolation, 128B-isolated inline `struct-atomic-*`
;;;     counters, and idempotent Drain-Before-Stop teardown.

(import :gerbil/runtime/thread
        :std/actor
        :std/actor/state
        :std/sync/atomic
        :std/sync/completion
        :std/sync/nursery
        :std/sync/threads
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-plan/plan
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-processor-count)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join!))

(export
  proto:/kontinuum-plas-wavefront
  ServerConvergencePolicy.
  compute-adaptive-nursery-capacity
  compute-adaptive-nursery-workers
  resolve-adaptive-nursery-workers
  ;; Expert Affinity Sketch + Spatial Coalescing + Gray-Code + HW-UCT
  make-expert-sketch
  expert-sketch-set!
  expert-sketch-popcnt
  expert-sketch-marginal-popcnt
  expert-sketch-hamming
  plas-spatial-coalesce-waves
  plas-gray-code-sequence-waves
  plas-hardware-aware-uct-select
  ;; Completion-backed Burst-Draining Native Wavefront Actor
  plas-wavefront-actor
  plas-wavefront-actor?
  plas-wavefront-actor-closed?
  plas-wavefront-actor-stats
  plas-spawn-wavefront-actor!
  plas-actor-submit!
  plas-actor-flush-waves!
  plas-actor-stop!
  ;; Structured Nursery + SRFI-226 Delimited Epistemic Search
  plas-run-delimited-epistemic-search-with-ops! plas-wavefront-actor-fault-count reset-plas-wavefront-actor-fault-count!)

(def *plas-wavefront-actor-fault-count* (make-atomic-fxbox 0))
(def (plas-wavefront-actor-fault-count) => :fixnum (atomic-fxbox-ref *plas-wavefront-actor-fault-count* (memory-order acquire)))
(def (reset-plas-wavefront-actor-fault-count!) => :void (atomic-fxbox-set! *plas-wavefront-actor-fault-count* 0 (memory-order release)) (void))
(def (%plas-wavefront-actor-record-fault! _e) (atomic-fxbox-fetch-add! *plas-wavefront-actor-fault-count* 1 (memory-order relaxed)) (void))

(def proto:/kontinuum-plas-wavefront
  "/tao3k/kontinuum/plas-wavefront/v1")

;; ============================================================================
;; 1. POO Policy Prototype & Hardware-Adaptive Nursery Parallelism Sizing
;; ============================================================================

(.def (ServerConvergencePolicy. self)
  namespace:           'server/http-plane/features/cluster-gateway
  feature:             'actor-full-server-convergence-protocol
  burst-drain-limit:   64
  vm-proc-cap-ratio:   1)

;; Pure hardware-adaptive nursery capacity matching Lean Section F laws:
;; strictly >= 1, bounded by active VM processors & host cores, antitone in pressure.
(def (compute-adaptive-nursery-capacity (pcores : :fixnum)
                                        (ecores : :fixnum)
                                        (vm-procs : :fixnum)
                                        (pressure : :fixnum))
  => :fixnum
  (let* ((eff-vm (fxmax 1 vm-procs))
         (eff-hw (fxmax 1 (fx+ (fxmax 0 pcores) (fxquotient (fxmax 0 ecores) 2))))
         (base   (fxmax 1 (fxmin eff-vm eff-hw))))
    (cond
     ((fx<= pressure 0) base)
     ((fx= pressure 1)  (fxmax 1 (fxquotient (fx* base 3) 4)))
     ((fx= pressure 2)  (fxmax 1 (fxquotient base 2)))
     (else              1))))

(def (compute-adaptive-nursery-workers (pcores : :fixnum)
                                       (ecores : :fixnum)
                                       (vm-procs : :fixnum)
                                       (pressure : :fixnum)
                                       (task-count : :fixnum))
  => :fixnum
  (if (fx<= task-count 0)
    0
    (fxmin task-count
           (compute-adaptive-nursery-capacity pcores ecores vm-procs pressure))))

(def (resolve-adaptive-nursery-workers (task-count : :fixnum)
                                       policy: (pol : :t := ServerConvergencePolicy.))
  => :fixnum
  (if (fx<= task-count 0)
    0
    (let* ((hw       (probe-adaptive-actor-hardware))
           (vm-procs (fxmax 1 (host-os-port-processor-count))))
      (using (h hw :- adaptive-hardware-sample)
        (compute-adaptive-nursery-workers
          h.pcores h.ecores vm-procs h.pressure-level task-count)))))

;; ============================================================================
;; 2. Expert Affinity Sketch + Spatial Coalescing + Gray-Code + HW-UCT
;; ============================================================================
;; Represent each Actor's 256-bit Expert Affinity Sketch as `u32vector[8]`
;; (exact 32 bytes, zero bignum boxing, 100% fixnum `fxbit-count` ops).

(def (make-expert-sketch)
  (make-u32vector 8 0))

(def (expert-sketch-set! (sk : :u32vector) (eid : :fixnum))
  (let* ((e    (fxand eid 255))
         (word (fxarithmetic-shift-right e 5))
         (bit  (fxand e 31)))
    (u32vector-set! sk word (fxior (u32vector-ref sk word) (fxarithmetic-shift 1 bit)))))

(def (expert-sketch-popcnt (sk : :u32vector))
  (let lp ((w 0) (acc 0))
    (if (fx>= w 8)
      acc
      (lp (fx+ w 1) (fx+ acc (fxbit-count (u32vector-ref sk w)))))))

(def (expert-sketch-marginal-popcnt (actor-sk : :u32vector) (hot-sk : :u32vector))
  (let lp ((w 0) (acc 0))
    (if (fx>= w 8)
      acc
      (let* ((fv (u32vector-ref actor-sk w))
             (hv (u32vector-ref hot-sk w))
             (nw (fxand fv (fxnot hv))))
        (lp (fx+ w 1) (fx+ acc (fxbit-count nw)))))))

(def (expert-sketch-hamming (a : :u32vector) (b : :u32vector))
  (let lp ((w 0) (acc 0))
    (if (fx>= w 8)
      acc
      (lp (fx+ w 1)
          (fx+ acc (fxbit-count (fxxor (u32vector-ref a w) (u32vector-ref b w))))))))

(def (%sketch-union-into! (dst : :u32vector) (src : :u32vector))
  (let lp ((w 0))
    (when (fx< w 8)
      (u32vector-set! dst w (fxior (u32vector-ref dst w) (u32vector-ref src w)))
      (lp (fx+ w 1)))))

(def (plas-spatial-coalesce-waves (sketches-vec : :vector) (wave-size : :fixnum))
  (let* ((t0      (host-clock-now-s))
         (n       (vector-length sketches-vec))
         (wsz     (fxmax 1 wave-size))
         (n-waves (quotient n wsz)))
    (if (fx<= n-waves 0)
      (values (vector) (vector) 0.0 0.0 0 (* 1e6 (- (host-clock-now-s) t0)))
      (let* ((naive-sum
              (let wlp ((w 0) (acc 0))
                (if (fx>= w n-waves)
                  acc
                  (let ((u (make-expert-sketch))
                        (base (fx* w wsz)))
                    (let ilp ((i 0))
                      (when (fx< i wsz)
                        (%sketch-union-into! u (vector-ref sketches-vec (fx+ base i)))
                        (ilp (fx+ i 1))))
                    (wlp (fx+ w 1) (+ acc (expert-sketch-popcnt u)))))))
             (used     (make-u8vector n 0))
             (waves    (make-vector n-waves #f))
             (wsks     (make-vector n-waves #f))
             (coal-sum 0))
        (let wlp ((w 0))
          (when (fx< w n-waves)
            (let ((seed (let slp ((i 0)) (if (= (u8vector-ref used i) 0) i (slp (fx+ i 1)))))
                  (widx (make-u32vector wsz 0))
                  (wsk  (make-expert-sketch)))
              (u8vector-set! used seed 1)
              (u32vector-set! widx 0 seed)
              (%sketch-union-into! wsk (vector-ref sketches-vec seed))
              (let klp ((slot 1))
                (when (fx< slot wsz)
                  (let ((best-i -1)
                        (best-c 999999))
                    (let flp ((i 0))
                      (when (fx< i n)
                        (when (= (u8vector-ref used i) 0)
                          (let ((c (expert-sketch-marginal-popcnt (vector-ref sketches-vec i) wsk)))
                            (when (fx< c best-c)
                              (set! best-c c)
                              (set! best-i i))))
                        (flp (fx+ i 1))))
                    (u8vector-set! used best-i 1)
                    (u32vector-set! widx slot best-i)
                    (%sketch-union-into! wsk (vector-ref sketches-vec best-i)))
                  (klp (fx+ slot 1))))
              (vector-set! waves w widx)
              (vector-set! wsks  w wsk)
              (set! coal-sum (+ coal-sum (expert-sketch-popcnt wsk))))
            (wlp (fx+ w 1))))
        (let* ((plan-us   (* 1e6 (- (host-clock-now-s) t0)))
               (naive-avg (/ (exact->inexact naive-sum) (exact->inexact n-waves)))
               (coal-avg  (/ (exact->inexact coal-sum)  (exact->inexact n-waves)))
               (red-pct   (if (> naive-sum 0)
                            (inexact->exact (round (* 100.0 (/ (exact->inexact (- naive-sum coal-sum))
                                                               (exact->inexact naive-sum)))))
                            0)))
          (values waves wsks naive-avg coal-avg red-pct plan-us))))))

(def (plas-gray-code-sequence-waves (wave-sketches : :vector))
  (let ((m (vector-length wave-sketches)))
    (if (fx<= m 0)
      (values (make-u32vector 0 0) 0 0 0)
      (let* ((naive-h
              (let lp ((i 0) (acc 0))
                (if (fx>= (fx+ i 1) m)
                  acc
                  (lp (fx+ i 1)
                      (+ acc (expert-sketch-hamming (vector-ref wave-sketches i)
                                                    (vector-ref wave-sketches (fx+ i 1))))))))
             (used   (make-u8vector m 0))
             (order  (make-u32vector m 0))
             (gray-h 0))
        (u8vector-set! used 0 1)
        (u32vector-set! order 0 0)
        (let lp ((step 1) (cur 0))
          (when (fx< step m)
            (let ((best-j -1)
                  (best-d 999999)
                  (csk    (vector-ref wave-sketches cur)))
              (let jlp ((j 0))
                (when (fx< j m)
                  (when (= (u8vector-ref used j) 0)
                    (let ((d (expert-sketch-hamming csk (vector-ref wave-sketches j))))
                      (when (fx< d best-d)
                        (set! best-d d)
                        (set! best-j j))))
                  (jlp (fx+ j 1))))
              (u8vector-set! used best-j 1)
              (u32vector-set! order step best-j)
              (set! gray-h (+ gray-h best-d))
              (lp (fx+ step 1) best-j))))
        (let ((red-pct (if (> naive-h 0)
                         (inexact->exact (round (* 100.0 (/ (exact->inexact (- naive-h gray-h))
                                                            (exact->inexact naive-h)))))
                         0)))
          (values order naive-h gray-h red-pct))))))

(def (plas-hardware-aware-uct-select candidates (hot-sketch : :u32vector)
                                     (k-experts : :fixnum) (lambda-bw : :flonum) (budget : :fixnum))
  (let* ((scored
          (map (lambda (c)
                 (let* ((fid  (car c))
                        (uct  (cadr c))
                        (sk   (caddr c))
                        (marg (expert-sketch-marginal-popcnt sk hot-sketch))
                        (prio (- uct (* lambda-bw (/ (exact->inexact marg) (exact->inexact (max 1 k-experts))))))
                        (free? (= marg 0)))
                   (list fid prio uct marg free?)))
               candidates))
         (sorted (let lp ((rest scored) (acc '()))
                   (if (null? rest)
                     acc
                     (let ((x (car rest)))
                       (lp (cdr rest)
                           (let ins ((xs acc))
                             (if (or (null? xs) (> (cadr x) (cadr (car xs))))
                               (cons x xs)
                               (cons (car xs) (ins (cdr xs))))))))))
         (picked (let lp ((rest sorted) (k 0) (acc '()))
                   (if (or (null? rest) (fx>= k budget))
                     (reverse acc)
                     (lp (cdr rest) (fx+ k 1) (cons (car rest) acc)))))
         (freeriders (let lp ((rest picked) (acc 0))
                       (if (null? rest) acc (lp (cdr rest) (if (car (cddddr (car rest))) (+ acc 1) acc))))))
    (values picked freeriders)))

;; ============================================================================
;; 3. Completion-Backed Burst-Draining Native `:std/actor` Wavefront Actor
;; ============================================================================
;; 128B-isolated inline atomic slots (`closed`, `submitted`, `rejected`, `flushes`,
;; `bursts`) eliminate all heap boxes, raw mutexes, and legacy `thread-receive`.

(defstruct plas-wavefront-actor
  ((thread        : :t)
   (ready         : Completion)
   (enqueue-drain : Completion)
   p0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 p12 p13 p14 p15
   ;; Packed `admission-state`: bit 0 = closed (0/1), bits 1.. = in-flight flush enqueuers.
   (admission-state :- :fixnum)
   q0 q1 q2 q3 q4 q5 q6 q7 q8 q9 q10 q11 q12 q13 q14 q15
   (submitted-count :- :fixnum)
   (rejected-count  :- :fixnum)
   (flush-count     :- :fixnum)
   (burst-count     :- :fixnum))
  final: #t)

(def (%wf-inc-submitted! (h : plas-wavefront-actor)) => :void
  (let lp ()
    (let ((cur (:- (struct-atomic-ref plas-wavefront-actor h submitted-count relaxed) :fixnum)))
      (unless (fx= (:- (struct-atomic-cas! plas-wavefront-actor h submitted-count
                                           cur (fx+ cur 1) relaxed) :fixnum)
                   cur)
        (lp))))
  (void))

(def (%wf-inc-rejected! (h : plas-wavefront-actor)) => :void
  (let lp ()
    (let ((cur (:- (struct-atomic-ref plas-wavefront-actor h rejected-count relaxed) :fixnum)))
      (unless (fx= (:- (struct-atomic-cas! plas-wavefront-actor h rejected-count
                                           cur (fx+ cur 1) relaxed) :fixnum)
                   cur)
        (lp))))
  (void))

(def (%wf-inc-flush! (h : plas-wavefront-actor)) => :void
  (let lp ()
    (let ((cur (:- (struct-atomic-ref plas-wavefront-actor h flush-count relaxed) :fixnum)))
      (unless (fx= (:- (struct-atomic-cas! plas-wavefront-actor h flush-count
                                           cur (fx+ cur 1) relaxed) :fixnum)
                   cur)
        (lp))))
  (void))

(def (%wf-inc-burst! (h : plas-wavefront-actor)) => :void
  (let lp ()
    (let ((cur (:- (struct-atomic-ref plas-wavefront-actor h burst-count relaxed) :fixnum)))
      (unless (fx= (:- (struct-atomic-cas! plas-wavefront-actor h burst-count
                                           cur (fx+ cur 1) relaxed) :fixnum)
                   cur)
        (lp))))
  (void))

(def (plas-wavefront-actor-closed? (h : plas-wavefront-actor)) => :boolean
  (fx= (fxand (:- (struct-atomic-ref plas-wavefront-actor h admission-state acquire) :fixnum) 1) 1))

(def (plas-wavefront-actor-stats (h : plas-wavefront-actor))
  `((protocol  . ,proto:/kontinuum-plas-wavefront)
    (closed    . ,(plas-wavefront-actor-closed? h))
    (submitted . ,(:- (struct-atomic-ref plas-wavefront-actor h submitted-count acquire) :fixnum))
    (rejected  . ,(:- (struct-atomic-ref plas-wavefront-actor h rejected-count acquire) :fixnum))
    (flushes   . ,(:- (struct-atomic-ref plas-wavefront-actor h flush-count acquire) :fixnum))
    (bursts    . ,(:- (struct-atomic-ref plas-wavefront-actor h burst-count acquire) :fixnum))))

(def (%wf-compute-flush-plan rev-queue (wsz : :fixnum))
  (let* ((items (reverse rev-queue))
         (n     (length items))
         (skv   (make-vector n #f)))
    (let ilp ((rest items) (i 0))
      (when (pair? rest)
        (vector-set! skv i (caddr (car rest)))
        (ilp (cdr rest) (fx+ i 1))))
    (let-values (((waves wsks navg cavg sp-red pus) (plas-spatial-coalesce-waves skv wsz)))
      (let-values (((gord nham gham gr-red) (plas-gray-code-sequence-waves wsks)))
        `((n-actors . ,n) (waves . ,waves) (wave-sketches . ,wsks) (gray-order . ,gord)
          (naive-avg-uniq . ,navg) (coal-avg-uniq . ,cavg) (spatial-red . ,sp-red)
          (naive-hamming . ,nham) (gray-hamming . ,gham) (gray-red . ,gr-red) (plan-us . ,pus))))))

(def (%wf-handle-msg h msg rev-queue)
  (cond
   ((and (pair? msg) (eq? (car msg) 'submit))
    (let ((aid (cadr msg))
          (uct (caddr msg))
          (sk  (cadddr msg)))
      (values #f (cons (list aid uct sk) rev-queue))))
   ((and (pair? msg) (eq? (car msg) 'flush))
    (let ((wsz  (cadr msg))
          (comp (caddr msg)))
      (%wf-inc-flush! h)
      (with-catch
        (lambda (ex)
          (when (Completion? comp) (completion-try-error! comp ex)))
        (lambda ()
          (let ((plan (%wf-compute-flush-plan rev-queue wsz)))
            (when (Completion? comp) (completion-try-post! comp plan)))))
      (values #f '())))
   ((and (pair? msg) (eq? (car msg) 'stop))
    (let ((comp (cadr msg)))
      ;; Drain any remaining queued messages in the mailbox before exiting.
      (let drain ((q rev-queue))
        (let ((nxt (mailbox-take-nonblocking!)))
          (cond
           ((eq? nxt mailbox-empty)
            (when (Completion? comp) (completion-try-post! comp 'stopped))
            (values #t '()))
           ((and (pair? nxt) (eq? (car nxt) 'flush))
            (%wf-inc-flush! h)
            (let ((fcomp (caddr nxt))
                  (fwsz  (cadr nxt)))
              (with-catch
                (lambda (ex) (when (Completion? fcomp) (completion-try-error! fcomp ex)))
                (lambda ()
                  (let ((plan (%wf-compute-flush-plan q fwsz)))
                    (when (Completion? fcomp) (completion-try-post! fcomp plan))))))
            (drain '()))
           ((and (pair? nxt) (eq? (car nxt) 'stop))
            (let ((scomp (cadr nxt)))
              (when (Completion? scomp) (completion-try-post! scomp 'stopped)))
            (drain q))
           ((and (pair? nxt) (eq? (car nxt) 'submit))
            (drain (cons (list (cadr nxt) (caddr nxt) (cadddr nxt)) q)))
           (else (drain q)))))))
   (else (values #f rev-queue))))

(def (plas-spawn-wavefront-actor!)
  (let* ((ready   (make-completion 'plas-wavefront-actor-ready))
         (edrain  (make-completion 'plas-wavefront-enqueue-drain))
         (h       (make-plas-wavefront-actor
                    #f ready edrain
                    #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f
                    0
                    #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f
                    0 0 0 0))
         (blim    (fxmax 1 (:- (.@ ServerConvergencePolicy. burst-drain-limit) :fixnum)))
         (th
          (spawn-actor
            (lambda ()
              (actor-local-state)
              (completion-try-post! ready #t)
              (let outer ((rev-q '()))
                (let ((first (mailbox-take-deadline! #f)))
                  (if (eq? first mailbox-empty)
                    (outer rev-q)
                    (let-values (((stop? q1) (%wf-handle-msg h first rev-q)))
                      (unless stop?
                        (%wf-inc-burst! h)
                        ;; Non-blocking burst drain up to `blim` queued items per wake.
                        (let burst ((q q1) (n 1))
                          (if (fx>= n blim)
                            (outer q)
                            (let ((nxt (mailbox-take-nonblocking!)))
                              (if (eq? nxt mailbox-empty)
                                (outer q)
                                (let-values (((s2 q2) (%wf-handle-msg h nxt q)))
                                  (unless s2
                                    (burst q2 (fx+ n 1))))))))))))))
            '()
            'kont-plas-wavefront
            (make-detached-thread-group 'kont-plas-wavefront))))
    (plas-wavefront-actor-thread-set! h th)
    (completion-wait! ready)
    h))

(def (%wf-admit-enqueue! (h : plas-wavefront-actor)) => :boolean
  (let lp ()
    (let ((cur (:- (struct-atomic-ref plas-wavefront-actor h admission-state acquire) :fixnum)))
      (if (fx= (fxand cur 1) 1)
        #f
        (if (fx= (:- (struct-atomic-cas! plas-wavefront-actor h admission-state
                                         cur (fx+ cur 2) acquire-release) :fixnum)
                 cur)
          #t
          (lp))))))

(def (%wf-release-enqueue! (h : plas-wavefront-actor)) => :void
  (let lp ()
    (let* ((cur (:- (struct-atomic-ref plas-wavefront-actor h admission-state acquire) :fixnum))
           (nxt (fx- cur 2)))
      (if (fx= (:- (struct-atomic-cas! plas-wavefront-actor h admission-state
                                       cur nxt acquire-release) :fixnum)
               cur)
        (when (fx= nxt 1)
          (completion-try-post! (plas-wavefront-actor-enqueue-drain h) #t))
        (lp))))
  (void))

(def (plas-actor-submit! actor-handle actor-id uct-score sketch-u32)
  (let ((h (:- actor-handle plas-wavefront-actor)))
    (if (not (%wf-admit-enqueue! h))
      (begin
        (%wf-inc-rejected! h)
        #f)
      (try
        (%wf-inc-submitted! h)
        (thread-send-fast! (plas-wavefront-actor-thread h)
                           (list 'submit actor-id uct-score sketch-u32))
        #t
        (finally (%wf-release-enqueue! h))))))

(def (plas-actor-flush-waves! actor-handle wave-size)
  (let ((h (:- actor-handle plas-wavefront-actor)))
    (if (not (%wf-admit-enqueue! h))
      (%wf-compute-flush-plan '() wave-size)
      (let ((comp (make-completion 'plas-wavefront-flush)))
        (try
          (thread-send-fast! (plas-wavefront-actor-thread h)
                             (list 'flush wave-size comp))
          (finally (%wf-release-enqueue! h)))
        (completion-wait! comp)))))

(def (plas-actor-stop! actor-handle)
  (let ((h (:- actor-handle plas-wavefront-actor)))
    ;; Atomic bit-0 close CAS: strictly waits for any in-flight enqueuers before
    ;; posting `'stop`, guaranteeing zero hung flush Completions and idempotent double-stop.
    (let lp ()
      (let ((cur (:- (struct-atomic-ref plas-wavefront-actor h admission-state acquire) :fixnum)))
        (if (fx= (fxand cur 1) 1)
          'stopped
          (let ((nxt (fxior cur 1)))
            (if (fx= (:- (struct-atomic-cas! plas-wavefront-actor h admission-state
                                             cur nxt acquire-release) :fixnum)
                     cur)
              (begin
                (when (fx> cur 0)
                  (completion-wait! (plas-wavefront-actor-enqueue-drain h)))
                (let ((comp (make-completion 'plas-wavefront-stop))
                      (th   (plas-wavefront-actor-thread h)))
                  (thread-send-fast! th (list 'stop comp))
                  (let ((res (completion-wait! comp)))
                    (with-catch %plas-wavefront-actor-record-fault! (lambda () (host-thread-join! th 2.0)))
                    res)))
              (lp))))))))

;; ============================================================================
;; 4. Structured Nursery + SRFI-226 Delimited Epistemic Search
;; ============================================================================

(def (plas-run-delimited-epistemic-search-with-ops!
       root branch-specs query-q
       handle-fn fork-fn step-fn prune-fn query-fn promote-fn)
  (let* ((tag-search (make-prompt-token 'plas-epistemic-search))
         (tag-prune  (make-prompt-token 'plas-epistemic-prune))
         (pruned-cnt 0)
         (rollback-bytes 0))
    (call-with-control-prompt tag-search
      (lambda ()
        (with-control-mark 'epistemic-handle (handle-fn root)
          (lambda ()
            (let* ((marks (current-control-marks 'epistemic-handle))
                   (_ (unless (and (pair? marks) (eq? (car marks) (handle-fn root)))
                        (error "plas-run-delimited-epistemic-search!: missing continuation mark")))
                   (winner
                    (shift-to-control-prompt tag-search
                      (lambda (k-promote)
                        (let* ((n-branches (length branch-specs))
                               (n-workers  (resolve-adaptive-nursery-workers n-branches))
                               (results
                                (if (fx<= n-branches 0)
                                  '()
                                  (parallel-map
                                    (lambda (spec)
                                      (let ((cid   (car spec))
                                            (score (cadr spec))
                                            (steps (caddr spec)))
                                        (call-with-control-prompt tag-prune
                                          (lambda ()
                                            (let ((child (fork-fn root cid)))
                                              (with-control-mark 'epistemic-handle (handle-fn child)
                                                (lambda ()
                                                  (for-each (lambda (st)
                                                              (step-fn child (car st) (cadr st) (caddr st) (cadddr st)))
                                                            steps)
                                                  (if (<= score 0.0)
                                                    (abort-to-control-prompt tag-prune (list 'pruned cid (prune-fn child)))
                                                    (list 'alive cid score child (query-fn child query-q)))))))
                                          values)))
                                    branch-specs
                                    workers: (fxmax 1 n-workers))))
                               (best #f))
                          (for-each
                            (lambda (r)
                              (if (eq? (car r) 'pruned)
                                (begin
                                  (set! pruned-cnt (+ pruned-cnt 1))
                                  (set! rollback-bytes (+ rollback-bytes (caddr r))))
                                (when (or (not best) (> (caddr r) (caddr best)))
                                  (when best
                                    (set! pruned-cnt (+ pruned-cnt 1))
                                    (set! rollback-bytes (+ rollback-bytes (prune-fn (cadddr best)))))
                                  (set! best r))))
                            results)
                          (k-promote best))))))
              (unless winner (error "plas-run-delimited-epistemic-search!: all branches pruned"))
              (let ((new-gen (promote-fn (cadddr winner))))
                `((backend . ,(control-runtime-kind))
                  (winner-id . ,(cadr winner))
                  (winner-score . ,(caddr winner))
                  (winner-query . ,(car (cddddr winner)))
                  (promoted-gen . ,new-gen)
                  (pruned-count . ,pruned-cnt)
                  (rollback-bytes . ,rollback-bytes)))))))
      values)))
