;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.SpeculativePlane
;;; Feature:   ActorServingPlaneProtocol
;;;
;;; Native Gerbil-Actor `:std/actor` Parallel Sibling Branch Builders x 128-Byte
;;; Cache-Line-Isolated Inline MOP Atomics (`struct-atomic-*`) x Zero-Thread
;;; Static `DirectReplyPeer` Gather x SRFI-226 Delimited Algebraic Effect
;;; Verification (`runtime/residency/features/spec-tree-actors/actors.ss`).
;;;
;;; Formal grounding:
;;;   - Lean 4: `dev/proofs/lean/ActorServingPlaneProtocolSafety.lean`
;;;   - Quint:  `dev/proofs/quint/actor_serving_plane_spec.qnt`
;;;
;;; Typed AOT hot-path module: ZERO `Any`/`:t`, ZERO `(thread-sleep!`, ZERO condvars.

(import "./types.ss"
        :gerbil/runtime/thread
        :std/actor
        :std/actor/state
        :std/actor/interaction
        :std/sync/atomic
        :std/sync/completion
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/residency/vm-residency-governor
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-processor-count)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-alive?))

(export
        (interface-out SpecTreeActorsIface)
        make-spec-tree-actors-iface +spec-tree-max-nodes+ +spec-tree-max-depth+
        spec-tree-frontier create-spec-tree-frontier
        spec-tree-frontier-parents
        spec-tree-frontier-tokens
        spec-tree-frontier-depths
        spec-tree-frontier-ancestor-mask
        spec-tree-frontier-level-buckets
        spec-tree-frontier-node-count
        spec-tree-atomic-append!
        spec-tree-finalize!
        spec-tree-extract-winning-path
        spec-tree-verify-frontier!
        spec-tree-telemetry
        proto:/kontinuum-spec-tree
        spec-tree-default-worker-count
        spawn-spec-tree-actor-pool!
        stop-spec-tree-actor-pool!
        build-spec-tree-parallel!
        spec-tree-actors-fault-count
        reset-spec-tree-actors-fault-count!)

(def *spec-tree-actors-fault-count* (make-atomic-fxbox 0))
(def (spec-tree-actors-fault-count) => :fixnum (atomic-fxbox-ref *spec-tree-actors-fault-count* (memory-order acquire)))
(def (reset-spec-tree-actors-fault-count!) (atomic-fxbox-set! *spec-tree-actors-fault-count* 0 (memory-order release)) (void))
(def (%spec-tree-actors-record-fault! _e) (atomic-fxbox-fetch-add! *spec-tree-actors-fault-count* 1 (memory-order relaxed)) (void))

(def +spec-tree-max-nodes+ 32)
(def +spec-tree-max-depth+ 12)

(def *st-trees-built*             (make-atomic-fxbox 0))
(def *st-actor-branches-built*    (make-atomic-fxbox 0))
(def *st-bonus-tokens-vs-linear*  (make-atomic-fxbox 0))
(def *st-cas-frontier-retries*    (make-atomic-fxbox 0))
(def *st-direct-reply-gathers*    (make-atomic-fxbox 0))
(def *st-direct-reply-dup-drops*  (make-atomic-fxbox 0))
(def *st-pressure-denials*        (make-atomic-fxbox 0))

;; Hardware-adaptive default worker count (never hardcoded to a fixed core count).
(def (spec-tree-default-worker-count) => :fixnum
  (let ((procs (:- (host-os-port-processor-count) :fixnum)))
    (fxmin 8 (fxmax 2 procs))))

;; Wait-free 128-byte cache-line-isolated inline MOP Speculative Tree Frontier
;; (ZERO mutexes, ZERO boxed AtomicFxBox indirection across Actor branch actors!).
(defstruct spec-tree-frontier
  ((max-nodes     :  :fixnum)
   (next-idx      :- :fixnum)   ;; inline atomic cursor (starts at 1 after root 0)
   (_p01 : :fixnum) (_p02 : :fixnum) (_p03 : :fixnum) (_p04 : :fixnum)
   (_p05 : :fixnum) (_p06 : :fixnum) (_p07 : :fixnum) (_p08 : :fixnum)
   (_p09 : :fixnum) (_p10 : :fixnum) (_p11 : :fixnum) (_p12 : :fixnum)
   (_p13 : :fixnum) (_p14 : :fixnum) (_p15 : :fixnum) (_p16 : :fixnum)
   (committed     :- :fixnum)   ;; inline atomic count of fully initialized nodes
   (parents       :  :vector)   ;; vector[max-nodes] of fixnum (-1 for root, 0..i-1 for child)
   (tokens        :  :vector)   ;; vector[max-nodes] of fixnum
   (depths        :  :vector)   ;; vector[max-nodes] of fixnum
   (ancestor-mask :  :vector)   ;; vector[max-nodes] of exact integer bitmask
   (level-buckets :  :vector))  ;; vector[max-depth+1] of list of node indices
  final: #t
  id: tao3k/kontinuum#spec-tree-frontier)

(def (spec-tree-frontier-node-count (f : spec-tree-frontier)) => :fixnum
  (:- (struct-atomic-ref spec-tree-frontier f next-idx acquire) :fixnum))

(def (%frontier-inc-committed! (f : spec-tree-frontier)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref spec-tree-frontier f committed acquire) :fixnum))
           (prev (:- (struct-atomic-cas! spec-tree-frontier f committed cur (fx+ cur 1) acquire-release) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (create-spec-tree-frontier (root-tok : :fixnum) (max-nodes : :fixnum := 16)) => spec-tree-frontier
  (let* ((cap (fxmin +spec-tree-max-nodes+ (fxmax 1 max-nodes)))
         (ps  (make-vector cap -1))
         (ts  (make-vector cap 0))
         (ds  (make-vector cap 0))
         (am  (make-vector cap 0))
         (lb  (make-vector (fx+ +spec-tree-max-depth+ 1) '())))
    (vector-set! ps 0 -1)
    (vector-set! ts 0 root-tok)
    (vector-set! ds 0 0)
    (vector-set! am 0 1)
    (make-spec-tree-frontier cap 1
                             0 0 0 0 0 0 0 0
                             0 0 0 0 0 0 0 0
                             1 ps ts ds am lb)))

;; Wait-free inline MOP CAS slot reservation enforcing topological causality `0 <= parent < idx`.
;; Multiple Actor Gerbil Actors append sibling branches concurrently with ZERO mutexes!
(def (spec-tree-atomic-append! (f : spec-tree-frontier) (parent-idx : :fixnum) (tok : :fixnum)) => :fixnum
  (let ((cap (spec-tree-frontier-max-nodes f))
        (ds  (spec-tree-frontier-depths f)))
    (if (fx< parent-idx 0)
      -1
      (let lp ()
        (let ((cur (:- (struct-atomic-ref spec-tree-frontier f next-idx acquire) :fixnum)))
          (cond
           ((or (fx>= cur cap) (fx>= parent-idx cur)) -1)
           ((fx>= (:- (vector-ref ds parent-idx) :fixnum) +spec-tree-max-depth+) -1)
           ((fx= (:- (struct-atomic-cas! spec-tree-frontier f next-idx cur (fx+ cur 1) acquire-release) :fixnum) cur)
            (let ((new-d (fx+ (:- (vector-ref ds parent-idx) :fixnum) 1)))
              (vector-set! (spec-tree-frontier-parents f) cur parent-idx)
              (vector-set! (spec-tree-frontier-tokens f)  cur tok)
              (vector-set! ds cur new-d)
              (%frontier-inc-committed! f)
              cur))
           (else
            (atomic-fxbox-fetch-add! *st-cas-frontier-retries* 1 (memory-order relaxed))
            (lp))))))))

;; Finalize topological ancestor masks & depth-parallel level buckets.
(def (spec-tree-finalize! (f : spec-tree-frontier)) => :fixnum
  (let* ((n  (spec-tree-frontier-node-count f))
         (ps (spec-tree-frontier-parents f))
         (ds (spec-tree-frontier-depths f))
         (am (spec-tree-frontier-ancestor-mask f))
         (lb (spec-tree-frontier-level-buckets f))
         (max-d 0))
    (let clp ((d 0))
      (when (fx<= d +spec-tree-max-depth+)
        (vector-set! lb d '())
        (clp (fx+ d 1))))
    (vector-set! am 0 1)
    (vector-set! lb 0 '(0))
    (let lp ((i 1))
      (when (fx< i n)
        (let* ((p (:- (vector-ref ps i) :fixnum))
               (d (fx+ (:- (vector-ref ds p) :fixnum) 1)))
          (when (or (fx< p 0) (fx>= p i))
            (error "spec-tree causality violation" i p))
          (vector-set! ds i d)
          (vector-set! am i (bitwise-ior (vector-ref am p) (arithmetic-shift 1 i)))
          (vector-set! lb d (cons i (vector-ref lb d)))
          (when (fx> d max-d) (set! max-d d)))
        (lp (fx+ i 1))))
    ;; Reverse each depth bucket to canonical ascending node index order.
    (let rlp ((d 0))
      (when (fx<= d max-d)
        (vector-set! lb d (reverse (vector-ref lb d)))
        (rlp (fx+ d 1))))
    (atomic-fxbox-fetch-add! *st-trees-built* 1 (memory-order relaxed))
    max-d))

;; Exact winning-path extraction & strict dominance telemetry vs linear branch 0.
(def (spec-tree-extract-winning-path (f : spec-tree-frontier) (target-next : :vector))
  (let* ((n  (spec-tree-frontier-node-count f))
         (ps (spec-tree-frontier-parents f))
         (ts (spec-tree-frontier-tokens f))
         ;; 1. Linear branch-0 baseline (always first child)
         (lin-acc
          (let llp ((cur 0) (acc 1))
            (let ((fc (let flp ((c (fx+ cur 1)))
                        (cond
                         ((fx>= c n) -1)
                         ((fx= (:- (vector-ref ps c) :fixnum) cur) c)
                         (else (flp (fx+ c 1)))))))
              (if (and (fx>= fc 0)
                       (fx= (:- (vector-ref ts fc) :fixnum)
                            (:- (vector-ref target-next cur) :fixnum)))
                (llp fc (fx+ acc 1))
                acc)))))
    ;; 2. Full tree winning path across ALL sibling branches
    (let tlp ((cur 0) (path '(0)) (toks '()))
      (let* ((want (:- (vector-ref target-next cur) :fixnum))
             (mc (let mlp ((c (fx+ cur 1)))
                   (cond
                    ((fx>= c n) -1)
                    ((and (fx= (:- (vector-ref ps c) :fixnum) cur)
                          (fx= (:- (vector-ref ts c) :fixnum) want))
                     c)
                    (else (mlp (fx+ c 1)))))))
        (if (fx< mc 0)
          (let* ((committed-toks (reverse (cons want toks)))
                 (acc (length committed-toks))
                 (gain (fxmax 0 (fx- acc lin-acc))))
            (when (fx> gain 0)
              (atomic-fxbox-fetch-add! *st-bonus-tokens-vs-linear* gain (memory-order relaxed)))
            (values cur (reverse path) committed-toks lin-acc))
          (tlp mc (cons mc path) (cons want toks)))))))

(def (spec-tree-telemetry)
  (hash ("trees_built" (atomic-fxbox-ref *st-trees-built* (memory-order acquire)))
        ("actor_branches_built" (atomic-fxbox-ref *st-actor-branches-built* (memory-order acquire)))
        ("bonus_tokens_over_linear" (atomic-fxbox-ref *st-bonus-tokens-vs-linear* (memory-order acquire)))
        ("cas_frontier_retries" (atomic-fxbox-ref *st-cas-frontier-retries* (memory-order acquire)))
        ("direct_reply_gathers" (atomic-fxbox-ref *st-direct-reply-gathers* (memory-order acquire)))
        ("direct_reply_dup_drops" (atomic-fxbox-ref *st-direct-reply-dup-drops* (memory-order acquire)))
        ("pressure_denials" (atomic-fxbox-ref *st-pressure-denials* (memory-order acquire)))))

;;; ── Native Gerbil-Actor `:std/actor` Parallel Sibling Branch Builders ──────

(def proto:/kontinuum-spec-tree "/tao3k/kontinuum/spec-tree/v1")

(def (%spec-tree-expiry-epoch-s (timeo : :real)) => :integer
  (inexact->exact (ceiling (+ (host-clock-now-s) (exact->inexact timeo)))))

;; 128-byte cache-line-isolated zero-thread `DirectReplyPeer` gather target.
;; Uses exact-once fixnum bitmask CAS (`settled-mask`, `branch-count <= 58`) or
;; per-branch AtomicFxBox vector (`overflow-flags`) + ONE shared `Completion`.
(defstruct %spec-tree-gather-target
  ((branch-count   :  :fixnum)
   (settled-mask   :- :fixnum)
   (overflow-flags :- :object)
   (_p01 : :fixnum) (_p02 : :fixnum) (_p03 : :fixnum) (_p04 : :fixnum)
   (_p05 : :fixnum) (_p06 : :fixnum) (_p07 : :fixnum) (_p08 : :fixnum)
   (_p09 : :fixnum) (_p10 : :fixnum) (_p11 : :fixnum) (_p12 : :fixnum)
   (_p13 : :fixnum) (_p14 : :fixnum) (_p15 : :fixnum) (_p16 : :fixnum)
   (remaining      :- :fixnum)
   (done-comp      :  Completion))
  final: #t
  id: tao3k/kontinuum#spec-tree-gather-target)

(def (%spec-tree-try-claim-branch! (t : %spec-tree-gather-target) (idx : :fixnum)) => :boolean
  (using (gt t :- %spec-tree-gather-target)
    (cond
     ((or (fx< idx 0) (fx>= idx gt.branch-count)) #f)
     ((not gt.overflow-flags)
      (let ((bit (fxarithmetic-shift-left 1 idx)))
        (let lp ()
          (let ((cur (:- (struct-atomic-ref %spec-tree-gather-target gt settled-mask acquire) :fixnum)))
            (if (not (fx= (fxand cur bit) 0))
              #f
              (let ((prev (:- (struct-atomic-cas! %spec-tree-gather-target gt settled-mask
                                                  cur (fxior cur bit) acquire-release) :fixnum)))
                (if (fx= prev cur) #t (lp))))))))
     (else
      (let ((flag (:- (vector-ref (:- gt.overflow-flags :vector) idx) AtomicFxBox)))
        (fx= (atomic-fxbox-compare-and-swap! flag 0 1 (memory-order sequentially-consistent)) 0))))))

(def (%spec-tree-dec-remaining! (t : %spec-tree-gather-target)) => :fixnum
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref %spec-tree-gather-target t remaining sequentially-consistent) :fixnum))
           (next (fx- cur 1))
           (prev (:- (struct-atomic-cas! %spec-tree-gather-target t remaining cur next sequentially-consistent) :fixnum)))
      (if (fx= prev cur) next (lp)))))

;; Static zero-allocation `DirectReplyPeer` callback invoked directly inside
;; the replying `LocalActor` worker's `send-reply!` (ZERO caller threads,
;; ZERO per-branch closures, ZERO caller mailbox wakeups until last branch!).
(def (%spec-tree-branch-reply-cb target (seqno : :fixnum) _msg)
  (let ((gt (:- target %spec-tree-gather-target)))
    (if (%spec-tree-try-claim-branch! gt seqno)
      (when (fx= (%spec-tree-dec-remaining! gt) 0)
        (completion-try-post! (%spec-tree-gather-target-done-comp gt) #t))
      (atomic-fxbox-fetch-add! *st-direct-reply-dup-drops* 1 (memory-order relaxed))))
  (void))

(def (%spec-tree-local-actor-alive? (pr : LocalActor)) => :boolean
  (host-thread-alive? (LocalActor-thread pr)))

(def (spawn-spec-tree-actor-pool! (n-workers : :fixnum := (spec-tree-default-worker-count)))
  (let* ((nw (fxmax 1 n-workers))
         (pool (make-vector nw)))
    (let lp ((i 0))
      (when (fx< i nw)
        (let* ((ready (make-completion 'spec-tree-worker-ready))
               (aname (string->symbol (string-append "kont-spec-tree-worker-" (number->string i))))
               (th
                (spawn-actor
                  (lambda ()
                    (actor-local-state)
                    (completion-try-post! ready #t)
                    (let wlp ()
                      (<- protocol: proto:/kontinuum-spec-tree
                          (['append-branch frontier start-parent branch-tokens]
                           (let blp ((p (:- start-parent :fixnum)) (xs branch-tokens) (added 0))
                             (if (null? xs)
                               (begin
                                 (atomic-fxbox-fetch-add! *st-actor-branches-built* 1 (memory-order relaxed))
                                 (--> added))
                               (let ((nid (spec-tree-atomic-append! (:- frontier spec-tree-frontier) p (:- (car xs) :fixnum))))
                                 (if (fx< nid 0)
                                   (begin
                                     (atomic-fxbox-fetch-add! *st-actor-branches-built* 1 (memory-order relaxed))
                                     (--> added))
                                   (blp nid (cdr xs) (fx+ added 1))))))
                           (wlp))
                          ('stop
                           (--> 'stopped)))))
                  '()
                  aname
                  #f)))
          (completion-wait! ready)
          (vector-set! pool i (LocalActor th)))
        (lp (fx+ i 1))))
    pool))

(def (stop-spec-tree-actor-pool! (pool : :vector))
  (let ((n (vector-length pool)))
    (let lp ((i 0))
      (when (fx< i n)
        (with-catch (lambda (_) (%spec-tree-actors-record-fault! #f) 'stopped)
          (lambda () (actor-call (:- (vector-ref pool i) Peer) 'stop proto:/kontinuum-spec-tree timeout: 5.0)))
        (lp (fx+ i 1))))))

;; Fan out `K` sibling speculative branches in parallel across the Native-Actor Actor Pool
;; into ONE 128B-isolated inline-atomic frontier using zero-thread static `DirectReplyPeer`
;; callbacks + `thread-send-fast!`, then finalize & emit SRFI-226 algebraic effect!
(def (build-spec-tree-parallel! (pool : :vector) (root-tok : :fixnum)
                                (branches : :list) (max-nodes : :fixnum := 16))
  ;; Clamp speculative tree frontier capacity & suppress actor fanout under pressure/OPEN.
  (let* ((eff-max (:- (let-values (((ag? ma? lvl) (vm-residency-state)))
                        (vm-residency-spec-tree-node-cap max-nodes ag? ma? lvl))
                      :fixnum))
         (f  (create-spec-tree-frontier root-tok eff-max))
         (nw (vector-length pool))
         (k  (if (fx<= eff-max 1) 0 (length branches))))
    (when (and (fx<= eff-max 1) (pair? branches))
      (atomic-fxbox-fetch-add! *st-pressure-denials* 1 (memory-order relaxed))
      (vm-residency-governor-record-spec-tree-denial!))
    (when (fx> k 0)
      (let* ((done-comp (make-completion 'spec-tree-gather-done))
             (ovf (if (fx> k 58)
                    (let ((v (make-vector k)))
                      (let ilp ((j 0))
                        (when (fx< j k)
                          (vector-set! v j (make-atomic-fxbox 0))
                          (ilp (fx+ j 1))))
                      v)
                    #f))
             (target (make-%spec-tree-gather-target k 0 ovf
                                                    0 0 0 0 0 0 0 0
                                                    0 0 0 0 0 0 0 0
                                                    k done-comp))
             (exp-s  (%spec-tree-expiry-epoch-s 5.0))
             (fallback-comps '()))
        (let lp ((bs branches) (i 0))
          (when (pair? bs)
            (let ((peer (vector-ref pool (fxremainder i nw))))
              (cond
               ((LocalActor? peer)
                (let ((la (:- peer LocalActor)))
                  (if (%spec-tree-local-actor-alive? la)
                    (let* ((rp  (DirectReplyPeer %spec-tree-branch-reply-cb target proto:/kontinuum-spec-tree i))
                           (env (Envelope source: rp
                                          dest: la
                                          message: ['append-branch f 0 (car bs)]
                                          protocol: proto:/kontinuum-spec-tree
                                          options: (Options expire: exp-s
                                                            continue: (ReplyOption seqno: i)))))
                      (thread-send-fast! (LocalActor-thread la) env))
                    (%spec-tree-branch-reply-cb target i 0))))
               (else
                ;; Remote Peer fallback: settle the same exact-once gather slot on completion.
                (let ((c (actor-call-async (:- peer Peer) ['append-branch f 0 (car bs)]
                                           proto:/kontinuum-spec-tree timeout: 5.0)))
                  (set! fallback-comps (cons (cons i c) fallback-comps)))))
              (lp (cdr bs) (fx+ i 1)))))
        (for-each
          (lambda (ic)
            (completion-wait! (cdr ic))
            (%spec-tree-branch-reply-cb target (car ic) 0))
          fallback-comps)
        (completion-wait! done-comp)
        (atomic-fxbox-fetch-add! *st-direct-reply-gathers* 1 (memory-order relaxed))))
    (let ((max-d (spec-tree-finalize! f)))
      (try-perform! 'spec-tree-ready
                    (cons (spec-tree-frontier-node-count f) max-d)
                    (lambda () #f))
      (values f max-d))))

;; Execute live C11/Metal Zero-Clone Depth-Parallel Parent-Indexed
;; Spec-Tree Verification directly from an inline-atomic `spec-tree-frontier`.
;; Returns `(values n-accepted win-node lin-branch0-acc)` and records live telemetry.
(def (spec-tree-verify-frontier! eng bc seq (cur-pos : :fixnum)
                                 (f : spec-tree-frontier)
                                 (det : :fixnum)
                                 out-acc-s32)
  ;; Fail-closed residency firewall before C11/Metal spec-tree verification.
  (if (not (vm-residency-current-gpu-wave-admissible?))
    (begin
      (atomic-fxbox-fetch-add! *st-pressure-denials* 1 (memory-order relaxed))
      (vm-residency-governor-record-spec-tree-denial!)
      (values 0 -1 0))
    (let* ((n (spec-tree-frontier-node-count f))
         (ts (spec-tree-frontier-tokens f))
         (ps (spec-tree-frontier-parents f))
         (tok-s32 (make-s32vector n 0))
         (par-s32 (make-s32vector n -1))
         (meta-s32 (make-s32vector 2 0)))
    (let lp ((i 0))
      (when (fx< i n)
        (s32vector-set! tok-s32 i (:- (vector-ref ts i) :fixnum))
        (s32vector-set! par-s32 i (:- (vector-ref ps i) :fixnum))
        (lp (fx+ i 1))))
    (let* ((n-acc (engine-spec-tree-parent-verify-s32!
                    eng bc seq cur-pos tok-s32 par-s32 n det out-acc-s32 meta-s32))
           (win-n (s32vector-ref meta-s32 0))
           (lin-a (s32vector-ref meta-s32 1)))
      (when (and (fx> n-acc 0) (fx> n-acc lin-a))
        (atomic-fxbox-fetch-add! *st-bonus-tokens-vs-linear*
                                 (fx- n-acc lin-a) (memory-order relaxed)))
      (values n-acc win-n lin-a)))))

(defstruct %spec-tree-actors-adapter () final: #t)

(defmethod {default-worker-count %spec-tree-actors-adapter}
  (lambda (_self) (spec-tree-default-worker-count)))
(defmethod {create-frontier %spec-tree-actors-adapter}
  (lambda (_self root-tok max-nodes) (create-spec-tree-frontier root-tok max-nodes)))
(defmethod {frontier-node-count %spec-tree-actors-adapter}
  (lambda (_self f) (spec-tree-frontier-node-count f)))
(defmethod {atomic-append! %spec-tree-actors-adapter}
  (lambda (_self f parent-idx tok) (spec-tree-atomic-append! f parent-idx tok)))
(defmethod {finalize! %spec-tree-actors-adapter}
  (lambda (_self f) (spec-tree-finalize! f)))
(defmethod {extract-winning-path %spec-tree-actors-adapter}
  (lambda (_self f target-next) (spec-tree-extract-winning-path f target-next)))
(defmethod {telemetry %spec-tree-actors-adapter}
  (lambda (_self) (spec-tree-telemetry)))
(defmethod {spawn-actor-pool! %spec-tree-actors-adapter}
  (lambda (_self n-workers) (spawn-spec-tree-actor-pool! n-workers)))
(defmethod {stop-actor-pool! %spec-tree-actors-adapter}
  (lambda (_self pool) (stop-spec-tree-actor-pool! pool)))
(defmethod {build-parallel! %spec-tree-actors-adapter}
  (lambda (_self pool root-tok branches max-nodes)
    (build-spec-tree-parallel! pool root-tok branches max-nodes)))

(def (make-spec-tree-actors-iface)
  (SpecTreeActorsIface (make-%spec-tree-actors-adapter)))
