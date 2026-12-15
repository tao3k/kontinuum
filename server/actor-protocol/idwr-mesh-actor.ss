;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.ActorProtocol
;;; Feature: ActorZeroAllocProtocol
;;;
;;; Native `:std/actor` Selective-Mailbox Coalescing Mesh Actor & Real C11
;;; Compiler Execution Oracle (`REQ-IDWR-15`, `REQ-NAZAP-5`, ADR-0081):
;;;
;;;   1. Zero-Mutex Native `:std/actor` Selective Coalescing Core
;;;      (`spawn-selective-coalescing-actor!`, `idwr-mesh-actor-call`,
;;;       `idwr-mesh-actor-call-async`, `stop-idwr-mesh-actor!`):
;;;      - Replaces the legacy external mutex/condvar/append-list queue with
;;;        Gerbil-Actor's own native `:std/actor` (`LocalActor`, zero-hop
;;;        `DirectReplyPeer` `actor-call` / `actor-call-async`, inline atomic
;;;        `closed-slot`, and non-blocking selective `<- ... (else ...)`
;;;        mailbox extraction).
;;;      - Drains bursts of concurrent same-scope, same-tenant `'decide`
;;;        envelopes directly from the Actor's native Gambit mailbox while
;;;        preserving incompatible scopes/tenants/control messages untouched
;;;        in exact FIFO mailbox order.
;;;      - Delivers 1:1 replies directly via `send-reply!` (`DirectReplyPeer`)
;;;        with zero intermediate queue locks or reply envelopes.
;;;   2. Real C11 Compiler Execution Oracle (`make-clang-syntax-verifier-engine`):
;;;      - Runs real `/usr/bin/clang -fsyntax-only -Wall -Werror -std=c11` on
;;;        candidate C11 patches and parses stderr into structured conflict tags.

(import :gerbil/runtime/thread
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid host-process-resolve-executable host-process-run-capture)
        (only-in :tao3k/kontinuum/std/ops/runtime-paths runtime-scratch-path)
        (only-in :clan/poo/object .call)
        :std/actor
        :std/actor/state
        :std/error
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/pool
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/engine-mesh
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/ascent-mesh
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/actor-amb
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists?)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join!)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-c-compiler)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-update! atomic-box-update/old! atomic-box-try-set-once!))

(export proto:/kontinuum-idwr-mesh
        (struct-out idwr-mesh-actor-handle)
        spawn-selective-coalescing-actor!
        spawn-idwr-mesh-actor!
        idwr-mesh-actor-call
        idwr-mesh-actor-call-async
        stop-idwr-mesh-actor!
        idwr-mesh-actor-teardown-fault-count
        reset-idwr-mesh-actor-teardown-fault-count!
        make-clang-syntax-verifier-engine)

(def proto:/kontinuum-idwr-mesh "/tao3k/kontinuum/idwr-mesh/v1")

;; ============================================================================
;; 1. Sealed Native `:std/actor` Handle & Selective Coalescing Engine
;; ============================================================================

(defstruct idwr-mesh-actor-handle
  ((peer        :- LocalActor)
   (thread      :- :thread)
   (closed-slot :- :fixnum)) ;; inline atomic (0=open, 1=stopped)
  final: #t)

(defstruct idwr-mesh-error-reply
  ((error : :t))
  final: #t)

(def %idwr-mesh-actor-teardown-faults (make-atomic-fxbox 0))

(def (idwr-mesh-actor-teardown-fault-count) => :fixnum
  (:- (atomic-fxbox-ref %idwr-mesh-actor-teardown-faults (memory-order acquire)) :fixnum))

(def (reset-idwr-mesh-actor-teardown-fault-count!) => :void
  (atomic-fxbox-set! %idwr-mesh-actor-teardown-faults 0 (memory-order release))
  (void))

(def (%idwr-mesh-actor-fault-step! (thunk : :procedure)) => :void
  (with-catch
    (lambda (_e)
      (atomic-fxbox-fetch-add! %idwr-mesh-actor-teardown-faults 1 (memory-order relaxed))
      (void))
    (lambda ()
      (thunk)
      (void))))

(def (%deliver-envelope-reply! env ok? val) => :void
  (%idwr-mesh-actor-fault-step!
    (lambda ()
      (send-reply! (if ok? val (make-idwr-mesh-error-reply val)) env)))
  (void))

(def (%unwrap-mesh-reply reply)
  (if (idwr-mesh-error-reply? reply)
    (raise (idwr-mesh-error-reply-error reply))
    reply))

(def (%concat-s32-list (vecs : :list)) => :s32vector
  (let* ((tot (let lp ((xs vecs) (acc 0))
                (if (null? xs) acc (lp (cdr xs) (fx+ acc (s32vector-length (car xs)))))))
         (out (make-s32vector tot 0)))
    (let lp ((xs vecs) (off 0))
      (if (null? xs)
        out
        (let* ((v (car xs)) (n (s32vector-length v)))
          (do ((i 0 (fx+ i 1))) ((fx= i n))
            (s32vector-set! out (fx+ off i) (s32vector-ref v i)))
          (lp (cdr xs) (fx+ off n)))))))

(def (%concat-u32-list (vecs : :list)) => :u32vector
  (let* ((tot (let lp ((xs vecs) (acc 0))
                (if (null? xs) acc (lp (cdr xs) (fx+ acc (u32vector-length (car xs)))))))
         (out (make-u32vector tot 0)))
    (let lp ((xs vecs) (off 0))
      (if (null? xs)
        out
        (let* ((v (car xs)) (n (u32vector-length v)))
          (do ((i 0 (fx+ i 1))) ((fx= i n))
            (u32vector-set! out (fx+ off i) (u32vector-ref v i)))
          (lp (cdr xs) (fx+ off n)))))))

;; Reusable zero-mutex native `:std/actor` selective-mailbox coalescing runner.
;;   batch-fn: (lambda (batch) ...) where each item is `#(args envelope)`
;;   single-fn: (lambda (op args envelope) -> keep-running?)
;;   on-stop!: (lambda ...) cleanup hook invoked once on exit
(def (spawn-selective-coalescing-actor!
       (aname : :string)
       (batch-fn : :procedure)
       (single-fn : :procedure)
       on-stop!:        (on-stop! : :procedure := void)
       max-coalesce-m:  (max-m : :fixnum := 8)
       coalesce-wait-s: (cwait : :real := 0.005))
  => idwr-mesh-actor-handle
  (let* ((ready (make-completion 'idwr-mesh-actor-ready))
         (tg    (make-detached-thread-group (list 'kont-idwr-mesh-actor aname)))
         (hdl-b (make-atomic-box #f))
         (drain-compatible!
          (lambda (first-item sid0 dom0)
            (let ((deadline (if (and (> cwait 0.0) (fx> max-m 1))
                              (+ (exact->inexact (host-clock-now-s))
                                 (exact->inexact cwait))
                              0.0)))
              (let lp ((batch (list first-item)) (cnt 1))
                (if (fx>= cnt max-m)
                  (reverse batch)
                  ;; Native Gerbil-Actor deadline-bounded selective mailbox extraction:
                  ;; flushes IMMEDIATELY at 0ms once `max-m` fills, and blocks on
                  ;; native actor mailbox `timeout:` (zero `thread-sleep!`) until deadline!
                  (let ((rem (if (> deadline 0.0)
                               (- deadline (exact->inexact (host-clock-now-s)))
                               0.0)))
                    (if (> rem 0.0)
                      (with-catch
                        (lambda (_timeout-ex) (atomic-fxbox-fetch-add! %idwr-mesh-actor-teardown-faults 1 (memory-order relaxed)) (reverse batch))
                        (lambda ()
                          (<- protocol: proto:/kontinuum-idwr-mesh
                              timeout: rem
                              (['decide (and sid (? (lambda (s) (equal? s sid0))))
                                        (and dom (? (lambda (d) (and (fixnum? d) (fx= d dom0)))))
                                        . rest]
                               (lp (cons (vector (cons* sid dom rest) @envelope) batch)
                                   (fx+ cnt 1))))))
                      (<- protocol: proto:/kontinuum-idwr-mesh
                          (['decide (and sid (? (lambda (s) (equal? s sid0))))
                                    (and dom (? (lambda (d) (and (fixnum? d) (fx= d dom0)))))
                                    . rest]
                           (lp (cons (vector (cons* sid dom rest) @envelope) batch)
                               (fx+ cnt 1)))
                          (else
                           (reverse batch))))))))))
         (drain-orphans!
          (lambda ()
            (let lp ()
              (<- protocol: proto:/kontinuum-idwr-mesh
                  (_msg
                   (%deliver-envelope-reply! @envelope #f (Error "idwr-mesh-actor-stopped"))
                   (lp))
                  (else (void))))))
         (th
          (spawn-actor
            (lambda ()
              (actor-local-state)
              (completion-try-post! ready #t)
              (unwind-protect
                (let loop ()
                  (<- protocol: proto:/kontinuum-idwr-mesh
                      (['decide sid dom . rest]
                       (let* ((first-item (vector (cons* sid dom rest) @envelope))
                              (batch      (drain-compatible! first-item sid dom)))
                         (batch-fn batch))
                       (loop))
                      ([op . args]
                       (let ((keep? (single-fn op args @envelope)))
                         (when keep? (loop))))))
                (begin
                  (let ((h (atomic-box-ref hdl-b (memory-order acquire))))
                    (when (idwr-mesh-actor-handle? h)
                      (struct-atomic-fx-set! idwr-mesh-actor-handle h closed-slot 1 release)))
                  (%idwr-mesh-actor-fault-step! on-stop!)
                  (drain-orphans!))))
            '() (list 'kont-idwr-mesh-actor aname) tg)))
    (let ((hdl (make-idwr-mesh-actor-handle (LocalActor th) th 0)))
      (atomic-box-compare-and-swap! hdl-b #f hdl (memory-order release))
      (completion-wait! ready)
      hdl)))

;; ============================================================================
;; 2. Live Actor-Fanout Native Coalescing Mesh Actor (`REQ-IDWR-15`, `REQ-NAZAP-5`)
;; ============================================================================

(def (spawn-idwr-mesh-actor! gguf-path head-path
                             actor-name:       (aname : :string := "idwr-mesh-actor")
                             backend:          (bk : :string := "metal")
                             max-ssm-slots:    (mssm : :fixnum := 2)
                             max-batch:        (mb : :fixnum := 128)
                             max-seq-len:      (msl : :fixnum := 512)
                             emmu-capacity:    (ecap : :fixnum := 16)
                             max-coalesce-m:   (max-m : :fixnum := 8)
                             coalesce-wait-s:  (cwait : :real := 0.005))
  => idwr-mesh-actor-handle
  (let* ((rt      (idwr-emmu-rt-open gguf-path head-path backend: bk
                                     max-ssm-slots: mssm max-batch: mb
                                     max-seq-len: msl emmu-capacity: ecap))
         (scopes  (make-hash-table))  ;; scope-id -> #(scope weaver-domain emmu-slot)
         (closed? (make-atomic-box #f))
         (next-sl (make-atomic-box 0))
         (tot-req (make-atomic-box 0))
         (c-waves (make-atomic-box 0))
         (c-reqs  (make-atomic-box 0))
         (t-rejs  (make-atomic-box 0)))

    (def (cleanup-runtime!)
      (when (atomic-box-try-set-once! closed? #t)
        (hash-for-each (lambda (_k v) (idwr-emmu-scope-close! (vector-ref v 0))) scopes)
        (hash-clear! scopes)
        (idwr-emmu-rt-close! rt)))

    (def (dispatch-decide-batch! batch)
      (let* ((m-cnt (length batch))
             (args0 (vector-ref (car batch) 0))
             (sid   (car args0))
             (dom   (cadr args0))
             (ent   (hash-get scopes sid)))
        (atomic-box-update! tot-req (lambda (cur) (fx+ cur m-cnt)))
        (cond
          ((not ent)
           (for-each
             (lambda (it)
               (%deliver-envelope-reply!
                 (vector-ref it 1) #t
                 `((admitted? . #f) (reason . unknown-scope) (scope-id . ,sid))))
             batch))
          ((not (fx= (vector-ref ent 1) dom))
           (atomic-box-update! t-rejs (lambda (cur) (fx+ cur m-cnt)))
           (for-each
             (lambda (it)
               (%deliver-envelope-reply!
                 (vector-ref it 1) #t
                 `((admitted? . #f) (reason . cross-tenant-rejected)
                   (req-domain . ,dom) (scope-domain . ,(vector-ref ent 1)))))
             batch))
          ((fx= m-cnt 1)
           (let* ((it    (car batch))
                  (args  (vector-ref it 0))
                  (env   (vector-ref it 1))
                  (sc    (vector-ref ent 0))
                  (qt    (list-ref args 2))
                  (of    (list-ref args 3))
                  (ol    (list-ref args 4))
                  (nk    (list-ref args 5))
                  (seqno (if (fx> (length args) 6) (list-ref args 6) 1)))
             (with-catch
               (lambda (e) (%deliver-envelope-reply! env #f e))
               (lambda ()
                 (let-values (((ok? probs meta stats)
                               (idwr-emmu-scope-decide! sc dom qt of ol nk)))
                   (let* ((chosen (u32vector-ref meta 0))
                          (res    `((admitted?            . ,ok?)
                                    (verified?            . ,ok?)
                                    (winning-idx          . ,chosen)
                                    (chosen-slot          . ,chosen)
                                    (probs                . ,probs)
                                    (coalesced-batch-size . 1)
                                    (stats                . ,stats)))
                          (frame  (if ok?
                                    (idwr-mesh-result->fast-rpc-frame aname sc res nk seqno: seqno)
                                    #f)))
                     (%deliver-envelope-reply! env #t (cons (cons 'fast-rpc-frame frame) res))))))))
          (else
           ;; M >= 2 compatible same-scope, same-tenant requests -> ONE batched EMMU Multi-Fork wave!
           (unless (idwr-actor-coalesce-admitted? m-cnt 1 1 max-m m-cnt)
             (error "REQ-IDWR-15 violated in actor coalescer" m-cnt max-m))
           (atomic-box-update! c-waves (lambda (cur) (fx+ cur 1)))
           (atomic-box-update! c-reqs (lambda (cur) (fx+ cur m-cnt)))
           (let* ((sc       (vector-ref ent 0))
                  (q-vecs   (map (lambda (it) (list-ref (vector-ref it 0) 2)) batch))
                  (q-flat   (%concat-s32-list q-vecs))
                  (q-lens   (list->u32vector (map s32vector-length q-vecs)))
                  (o-flat   (%concat-s32-list (map (lambda (it) (list-ref (vector-ref it 0) 3)) batch)))
                  (o-lens   (%concat-u32-list (map (lambda (it) (list-ref (vector-ref it 0) 4)) batch)))
                  (o-counts (list->u32vector (map (lambda (it) (list-ref (vector-ref it 0) 5)) batch))))
             (with-catch
               (lambda (e)
                 (for-each (lambda (it) (%deliver-envelope-reply! (vector-ref it 1) #f e)) batch))
               (lambda ()
                 (let-values (((ok? op om stats)
                               (idwr-emmu-scope-decide-multi! sc dom m-cnt q-flat q-lens o-flat o-lens o-counts)))
                   (let lp ((rem batch) (t 0))
                     (unless (null? rem)
                       (let* ((it     (car rem))
                              (args   (vector-ref it 0))
                              (env    (vector-ref it 1))
                              (nk     (list-ref args 5))
                              (seqno  (if (fx> (length args) 6) (list-ref args 6) (fx+ t 1)))
                              (chosen (u32vector-ref om (fx* t 3)))
                              (pvec   (make-f32vector nk 0.0)))
                         (do ((k 0 (fx+ k 1))) ((fx= k nk))
                           (f32vector-set! pvec k (f32vector-ref op (fx+ (fx* t 21) k))))
                         (let* ((res   `((admitted?            . ,ok?)
                                         (verified?            . ,ok?)
                                         (winning-idx          . ,chosen)
                                         (chosen-slot          . ,chosen)
                                         (probs                . ,pvec)
                                         (coalesced-batch-size . ,m-cnt)
                                         (stats                . ,stats)))
                                (frame (if ok?
                                         (idwr-mesh-result->fast-rpc-frame aname sc res nk seqno: seqno)
                                         #f)))
                           (%deliver-envelope-reply! env #t (cons (cons 'fast-rpc-frame frame) res))))
                       (lp (cdr rem) (fx+ t 1))))))))))))

    (def (handle-single! op args env)
      (atomic-box-update! tot-req (lambda (cur) (fx+ cur 1)))
      (if (eq? op 'stop)
        (begin
          (cleanup-runtime!)
          (%deliver-envelope-reply! env #t 'stopped)
          #f)
        (begin
          (with-catch
            (lambda (e) (%deliver-envelope-reply! env #f e))
            (lambda ()
              (case op
                ((publish-scope)
                 (let* ((sid   (list-ref args 0))
                        (dom   (list-ref args 1))
                        (sig   (list-ref args 2))
                        (toks  (list-ref args 3))
                        (ghost (list-ref args 4))
                        (sl    (atomic-box-update/old! next-sl (lambda (cur) (fx+ cur 1)))))
                   (let ((sc (idwr-emmu-scope-open rt emmu-slot: sl weaver-domain: dom max-blocks: 64)))
                     (if (idwr-emmu-scope-publish! sc sig toks ghost)
                       (begin
                         (hash-put! scopes sid (vector sc dom sl))
                         (%deliver-envelope-reply! env #t `((published? . #t) (scope-id . ,sid) (emmu-slot . ,sl))))
                       (begin
                         (idwr-emmu-scope-close! sc)
                         (%deliver-envelope-reply! env #t `((published? . #f) (scope-id . ,sid))))))))
                ((memtree-recall)
                 (let* ((sid   (list-ref args 0))
                        (dom   (list-ref args 1))
                        (qt    (list-ref args 2))
                        (jpath (list-ref args 3))
                        (eret  (if (fx> (length args) 4) (list-ref args 4) '()))
                        (ent   (hash-get scopes sid)))
                   (cond
                     ((not ent) (%deliver-envelope-reply! env #t `((admitted? . #f) (reason . unknown-scope))))
                     ((not (fx= (vector-ref ent 1) dom))
                      (atomic-box-update! t-rejs (lambda (cur) (fx+ cur 1)))
                      (%deliver-envelope-reply! env #t `((admitted? . #f) (reason . cross-tenant-rejected))))
                     (else
                      (%deliver-envelope-reply! env #t
                        (memtree-journal-recall! (vector-ref ent 0) dom qt jpath
                                                 extra-retracted: eret))))))
                ((collaborate-mesh)
                 (let* ((sid   (list-ref args 0))
                        (dom   (list-ref args 1))
                        (mesh  (list-ref args 2))
                        (qt    (list-ref args 3))
                        (ghost (list-ref args 4))
                        (nopts (if (fx> (length args) 5) (list-ref args 5) 4))
                        (ent   (hash-get scopes sid)))
                   (cond
                     ((not ent) (%deliver-envelope-reply! env #t `((verified? . #f) (reason . unknown-scope))))
                     ((not (fx= (vector-ref ent 1) dom))
                      (atomic-box-update! t-rejs (lambda (cur) (fx+ cur 1)))
                      (%deliver-envelope-reply! env #t `((verified? . #f) (reason . cross-tenant-rejected))))
                     (else
                      (let* ((sc    (vector-ref ent 0))
                             (res   (.call mesh collaborate-step sc qt ghost))
                             (wsc   (cdr (assq 'winner-scope res)))
                             (frame (if (cdr (assq 'verified? res))
                                      (idwr-mesh-result->fast-rpc-frame aname sc res nopts seqno: (atomic-box-ref tot-req))
                                      #f)))
                        (when wsc (idwr-emmu-scope-close! wsc))
                        (%deliver-envelope-reply! env #t (cons (cons 'fast-rpc-frame frame) res)))))))
                ((stats)
                 (%deliver-envelope-reply! env #t
                   `((total-requests     . ,(atomic-box-ref tot-req))
                     (coalesced-waves    . ,(atomic-box-ref c-waves))
                     (coalesced-requests . ,(atomic-box-ref c-reqs))
                     (tenant-rejections  . ,(atomic-box-ref t-rejs))
                     (active-scopes      . ,(hash-length scopes)))))
                (else
                 (%deliver-envelope-reply! env #t `((error . unknown-op) (op . ,op)))))))
          #t)))

    (spawn-selective-coalescing-actor!
      aname
      dispatch-decide-batch!
      handle-single!
      on-stop!: cleanup-runtime!
      max-coalesce-m: max-m
      coalesce-wait-s: cwait)))

(def (idwr-mesh-actor-call (hdl : idwr-mesh-actor-handle) (op : :symbol) . args)
  (when (not (##fx= (:- (struct-atomic-ref idwr-mesh-actor-handle hdl closed-slot acquire) :fixnum) 0))
    (raise (Error "idwr-mesh-actor-stopped")))
  (%unwrap-mesh-reply
    (actor-direct-call (&idwr-mesh-actor-handle-peer hdl)
                              (cons op args)
                              proto:/kontinuum-idwr-mesh
                              timeout: 300.0)))

(def (idwr-mesh-actor-call-async (hdl : idwr-mesh-actor-handle) (op : :symbol) . args)
  => Completion
  (if (not (##fx= (:- (struct-atomic-ref idwr-mesh-actor-handle hdl closed-slot acquire) :fixnum) 0))
    (let ((c (make-completion 'idwr-mesh-actor-stopped)))
      (completion-try-error! c (Error "idwr-mesh-actor-stopped"))
      c)
    (actor-direct-call-async (&idwr-mesh-actor-handle-peer hdl)
                                    (cons op args)
                                    proto:/kontinuum-idwr-mesh
                                    timeout: 300.0)))

(def (stop-idwr-mesh-actor! (hdl : idwr-mesh-actor-handle))
  (let ((res (with-catch
               (lambda (_e) (atomic-fxbox-fetch-add! %idwr-mesh-actor-teardown-faults 1 (memory-order relaxed)) 'stopped)
               (lambda () (idwr-mesh-actor-call hdl 'stop)))))
    (%idwr-mesh-actor-fault-step! (lambda () (host-thread-join! (&idwr-mesh-actor-handle-thread hdl))))
    res))

;; ============================================================================
;; 3. Real C11 Compiler Execution Oracle (`clang -fsyntax-only -Wall -Werror`)
;; ============================================================================

(def (%str-contains? (hay : :string) (needle : :string)) => :boolean
  (rc-string-contains? hay needle))

(def (%read-all-string port)
  (let lp ((acc '()))
    (let ((ln (read-line port)))
      (if (eof-object? ln)
        (let join ((xs (reverse acc)) (out ""))
          (if (null? xs) out (join (cdr xs) (string-append out (car xs) "\n"))))
        (lp (cons ln acc))))))

(def (%classify-clang-stderr (err : :string)) => :symbol
  (cond
    ((%str-contains? err "undeclared identifier") 'undeclared-identifier)
    ((%str-contains? err "incompatible")          'type-mismatch)
    ((%str-contains? err "implicit conversion")   'implicit-conversion)
    ((%str-contains? err "expected ")             'syntax-error)
    (else                                         'compiler-error)))

(def %clang-tmp-seq (make-atomic-fxbox 0))

(def (%next-clang-tmp-path (prefix : :string) (ci : :fixnum)) => :string
  (let ((n (fx+ 1 (atomic-fxbox+/fetch! %clang-tmp-seq 1 (memory-order acquire-release)))))
    (string-append prefix "_" (number->string (host-process-current-pid)) "_"
                   (number->string n) "_" (number->string ci) ".c")))

(def (make-clang-syntax-verifier-engine eid cand-source-fn
                                        clang-path: (cbin :? :string := #f)
                                        tmp-prefix: (tpre : :string := (runtime-scratch-path "kont_clang_cand")))
  (let ((resolved-cbin (or cbin (host-default-c-compiler))))
    (make-verifier-engine
      eid
      (lambda (_self _child ci _probs prov)
        (let* ((src  (cand-source-fn ci prov))
               (path (%next-clang-tmp-path tpre ci)))
          (try
            (host-storage-call-with-output-file path (lambda (p) (display src p)))
            (let-values (((st out _to?)
                          (host-process-run-capture
                            resolved-cbin
                            (list "-fsyntax-only" "-Wall" "-Werror" "-std=c11" path)
                            stderr-to-stdout?: #t)))
              (if (fx= st 0)
                (values #t 'clang-c11-clean)
                (values #f (%classify-clang-stderr out))))
            (finally (when (host-storage-file-exists? path) (host-storage-delete-file path)))))))))
