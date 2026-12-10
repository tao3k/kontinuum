;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 18: Production True-SMP Coalescing Mesh Actor & Real Compiler Oracle
;;; (`server/actor-protocol/idwr-mesh-actor.ss`, `REQ-IDWR-15`, ADR-0081):
;;;
;;;   1. Live True-SMP Coalescing Actor (`spawn-idwr-mesh-actor!`, `idwr-mesh-actor-call`,
;;;      `stop-idwr-mesh-actor!`):
;;;      - Owns an `idwr-emmu-rt` + tenant-isolated EMMU Scope registry (`scope-id -> (sc . dom)`).
;;;      - Automatically drains bursts of concurrent same-scope, same-tenant `'decide`
;;;        requests from multiple OS threads and dispatches them in ONE batched
;;;        `idwr-emmu-scope-decide-multi!` (`EMMU Multi-Fork`, 2.39x GPU throughput, 0-ULP!),
;;;        strictly enforcing `REQ-IDWR-15` (same-tenant isolation + 1:1 reply conservation).
;;;      - Rejects cross-tenant requests fail-closed (`tenant-rejections++`) without ever
;;;        contaminating another tenant's batch.
;;;      - Serves `'publish-scope`, `'decide`, `'memtree-recall`, `'collaborate-mesh`,
;;;        `'stats`, and `'stop`, emitting 24-byte `fast-rpc` `OP_IDWR_DECIDE` frames.
;;;   2. Real C11 Compiler Execution Oracle (`make-clang-syntax-verifier-engine`):
;;;      - Runs real `/usr/bin/clang -fsyntax-only -Wall -Werror -std=c11` on candidate
;;;        C11 patches and parses real compiler stderr into structured symbolic conflict
;;;        tags (`'undeclared-identifier`, `'type-mismatch`, `'syntax-error`, ...) that
;;;        feed directly into `AscentCdclCriticEngine.` -> `:gerbil-ascent` CDCL backjumping!

(import (only-in :clan/poo/object .call)
        :std/error
        :std/sync/atomic
        :std/sync/completion
        :std/sync/mutex-guard
        :std/sync/threads
        :tao3k/kontinuum/server/actor-protocol/idwr-inline-router
        :tao3k/kontinuum/server/actor-protocol/idwr-engine-mesh
        :tao3k/kontinuum/server/actor-protocol/idwr-ascent-mesh
        :tao3k/kontinuum/server/http-plane/route-contract
        :tao3k/kontinuum/server/actor-protocol/idwr-actor-amb)

(export spawn-idwr-mesh-actor!
        idwr-mesh-actor-call
        stop-idwr-mesh-actor!
        make-clang-syntax-verifier-engine)

;;; =========================================================================
;;; 1. Native Lock-Free One-Shot Completion Reply & Owned-Guard Queue Helpers
;;; =========================================================================
(def (%make-reply-cell)
  (make-completion 'idwr-reply))

(def (%reply-deliver! cell ok? val)
  (if ok?
    (completion-try-post! cell val)
    (completion-try-error! cell val)))

(def (%reply-await! cell)
  (completion-wait! cell))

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

;;; =========================================================================
;;; 2. Live True-SMP Coalescing Mesh Actor (`REQ-IDWR-15`)
;;; =========================================================================
;; Handle: #(mu cv q-head-box thread running-box)
(def (spawn-idwr-mesh-actor! gguf-path head-path
                             actor-name:       (aname : :string := "idwr-mesh-actor")
                             backend:          (bk : :string := "metal")
                             max-ssm-slots:    (mssm : :fixnum := 2)
                             max-batch:        (mb : :fixnum := 128)
                             max-seq-len:      (msl : :fixnum := 512)
                             emmu-capacity:    (ecap : :fixnum := 16)
                             max-coalesce-m:   (max-m : :fixnum := 8)
                             coalesce-wait-s:  (cwait : :real := 0.005))
  (let* ((mu      (make-mutex 'idwr-mesh-actor-q))
         (cv      (make-condition-variable 'idwr-mesh-actor-cv))
         (q-box   (box '()))
         (run-box (box #t))
         (rt      (idwr-emmu-rt-open gguf-path head-path backend: bk
                                     max-ssm-slots: mssm max-batch: mb
                                     max-seq-len: msl emmu-capacity: ecap))
         (scopes  (make-hash-table))  ;; scope-id -> #(scope weaver-domain emmu-slot)
         (next-sl (box 0))
         (tot-req (box 0))
         (c-waves (box 0))
         (c-reqs  (box 0))
         (t-rejs  (box 0)))

    (def (pop-next-item!)
      (with-owned-mutex-wait mu
        (let lp ()
          (let ((q (unbox q-box)))
            (cond
             ((pair? q)
              (set-box! q-box (cdr q))
              (car q))
             ((not (unbox run-box)) #f)
             (else
              (%cv-wait-relock! mu cv)
              (lp)))))))

    ;; Drain additional compatible `'decide` requests (strictly same scope-id & same weaver-domain!).
    (def (drain-compatible-decides! first-item)
      (let* ((args0 (cadr first-item))
             (sid0  (car args0))
             (dom0  (cadr args0)))
        (when (and (> cwait 0.0) (fx> max-m 1))
          (thread-sleep! cwait))
        (with-owned-mutex-wait mu
          (let lp ((rem (unbox q-box)) (batch (list first-item)) (kept '()) (cnt 1))
            (if (or (null? rem) (fx>= cnt max-m))
              (begin
                (set-box! q-box (append (reverse kept) rem))
                (reverse batch))
              (let ((it (car rem)))
                (if (and (eq? (car it) 'decide)
                         (equal? (car (cadr it)) sid0)
                         (fx= (cadr (cadr it)) dom0))
                  (lp (cdr rem) (cons it batch) kept (fx+ cnt 1))
                  (lp (cdr rem) batch (cons it kept) cnt))))))))

    (def (dispatch-decide-batch! batch)
      (let* ((m-cnt (length batch))
             (args0 (cadr (car batch)))
             (sid   (car args0))
             (dom   (cadr args0))
             (ent   (hash-get scopes sid)))
        (set-box! tot-req (fx+ (unbox tot-req) m-cnt))
        (cond
          ((not ent)
           (for-each (lambda (it) (%reply-deliver! (caddr it) #t `((admitted? . #f) (reason . unknown-scope) (scope-id . ,sid)))) batch))
          ((not (fx= (vector-ref ent 1) dom))
           (set-box! t-rejs (fx+ (unbox t-rejs) m-cnt))
           (for-each
             (lambda (it)
               (%reply-deliver! (caddr it) #t
                                `((admitted? . #f) (reason . cross-tenant-rejected)
                                  (req-domain . ,dom) (scope-domain . ,(vector-ref ent 1)))))
             batch))
          ((fx= m-cnt 1)
           (let* ((it    (car batch))
                  (args  (cadr it))
                  (cell  (caddr it))
                  (sc    (vector-ref ent 0))
                  (qt    (list-ref args 2))
                  (of    (list-ref args 3))
                  (ol    (list-ref args 4))
                  (nk    (list-ref args 5))
                  (seqno (if (fx> (length args) 6) (list-ref args 6) 1)))
             (with-catch
               (lambda (e) (%reply-deliver! cell #f e))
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
                     (%reply-deliver! cell #t (cons (cons 'fast-rpc-frame frame) res))))))))
          (else
           ;; M >= 2 compatible same-scope, same-tenant requests -> ONE batched EMMU Multi-Fork wave!
           (unless (idwr-actor-coalesce-admitted? m-cnt 1 1 max-m m-cnt)
             (error "REQ-IDWR-15 violated in actor coalescer" m-cnt max-m))
           (set-box! c-waves (fx+ (unbox c-waves) 1))
           (set-box! c-reqs  (fx+ (unbox c-reqs) m-cnt))
           (let* ((sc       (vector-ref ent 0))
                  (q-vecs   (map (lambda (it) (list-ref (cadr it) 2)) batch))
                  (q-flat   (%concat-s32-list q-vecs))
                  (q-lens   (list->u32vector (map s32vector-length q-vecs)))
                  (o-flat   (%concat-s32-list (map (lambda (it) (list-ref (cadr it) 3)) batch)))
                  (o-lens   (%concat-u32-list (map (lambda (it) (list-ref (cadr it) 4)) batch)))
                  (o-counts (list->u32vector (map (lambda (it) (list-ref (cadr it) 5)) batch))))
             (with-catch
               (lambda (e)
                 (for-each (lambda (it) (%reply-deliver! (caddr it) #f e)) batch))
               (lambda ()
                 (let-values (((ok? op om stats)
                               (idwr-emmu-scope-decide-multi! sc dom m-cnt q-flat q-lens o-flat o-lens o-counts)))
                   (let lp ((rem batch) (t 0))
                     (unless (null? rem)
                       (let* ((it     (car rem))
                              (args   (cadr it))
                              (cell   (caddr it))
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
                           (%reply-deliver! cell #t (cons (cons 'fast-rpc-frame frame) res))))
                       (lp (cdr rem) (fx+ t 1))))))))))))

    (def (handle-single! op args cell)
      (set-box! tot-req (fx+ (unbox tot-req) 1))
      (with-catch
        (lambda (e) (%reply-deliver! cell #f e))
        (lambda ()
          (case op
            ((publish-scope)
             (let* ((sid   (list-ref args 0))
                    (dom   (list-ref args 1))
                    (sig   (list-ref args 2))
                    (toks  (list-ref args 3))
                    (ghost (list-ref args 4))
                    (sl    (unbox next-sl)))
               (set-box! next-sl (fx+ sl 1))
               (let ((sc (idwr-emmu-scope-open rt emmu-slot: sl weaver-domain: dom max-blocks: 64)))
                 (if (idwr-emmu-scope-publish! sc sig toks ghost)
                   (begin
                     (hash-put! scopes sid (vector sc dom sl))
                     (%reply-deliver! cell #t `((published? . #t) (scope-id . ,sid) (emmu-slot . ,sl))))
                   (begin
                     (idwr-emmu-scope-close! sc)
                     (%reply-deliver! cell #t `((published? . #f) (scope-id . ,sid))))))))
            ((memtree-recall)
             (let* ((sid   (list-ref args 0))
                    (dom   (list-ref args 1))
                    (qt    (list-ref args 2))
                    (jpath (list-ref args 3))
                    (eret  (if (fx> (length args) 4) (list-ref args 4) '()))
                    (ent   (hash-get scopes sid)))
               (cond
                 ((not ent) (%reply-deliver! cell #t `((admitted? . #f) (reason . unknown-scope))))
                 ((not (fx= (vector-ref ent 1) dom))
                  (set-box! t-rejs (fx+ (unbox t-rejs) 1))
                  (%reply-deliver! cell #t `((admitted? . #f) (reason . cross-tenant-rejected))))
                 (else
                  (%reply-deliver! cell #t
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
                 ((not ent) (%reply-deliver! cell #t `((verified? . #f) (reason . unknown-scope))))
                 ((not (fx= (vector-ref ent 1) dom))
                  (set-box! t-rejs (fx+ (unbox t-rejs) 1))
                  (%reply-deliver! cell #t `((verified? . #f) (reason . cross-tenant-rejected))))
                 (else
                  (let* ((sc    (vector-ref ent 0))
                         (res   (.call mesh collaborate-step sc qt ghost))
                         (wsc   (cdr (assq 'winner-scope res)))
                         (frame (if (cdr (assq 'verified? res))
                                  (idwr-mesh-result->fast-rpc-frame aname sc res nopts seqno: (unbox tot-req))
                                  #f)))
                    (when wsc (idwr-emmu-scope-close! wsc))
                    (%reply-deliver! cell #t (cons (cons 'fast-rpc-frame frame) res)))))))
            ((stats)
             (%reply-deliver! cell #t
                              `((total-requests     . ,(unbox tot-req))
                                (coalesced-waves    . ,(unbox c-waves))
                                (coalesced-requests . ,(unbox c-reqs))
                                (tenant-rejections  . ,(unbox t-rejs))
                                (active-scopes      . ,(hash-length scopes)))))
            ((stop)
             (hash-for-each (lambda (_k v) (idwr-emmu-scope-close! (vector-ref v 0))) scopes)
             (hash-clear! scopes)
             (idwr-emmu-rt-close! rt)
             (set-box! run-box #f)
             (%reply-deliver! cell #t 'stopped))
            (else
             (%reply-deliver! cell #t `((error . unknown-op) (op . ,op))))))))

    (let ((th (make-thread
                (lambda ()
                  (unwind-protect
                    (let loop ()
                      (when (unbox run-box)
                        (let ((item (pop-next-item!)))
                          (when item
                            (if (eq? (car item) 'decide)
                              (dispatch-decide-batch! (drain-compatible-decides! item))
                              (handle-single! (car item) (cadr item) (caddr item)))
                            (loop)))))
                    (let ((orphans
                           (with-owned-mutex-wait mu
                             (set-box! run-box #f)
                             (let ((rem (unbox q-box)))
                               (set-box! q-box '())
                               (%cv-broadcast! cv)
                               rem))))
                      (for-each
                        (lambda (it)
                          (%reply-deliver! (caddr it) #f (Error "idwr-mesh-actor-stopped")))
                        orphans))))
                (list 'kont-idwr-mesh-actor aname)
                (make-detached-thread-group (list 'kont-idwr-mesh-actor aname)))))
      (thread-start! th)
      (vector mu cv q-box th run-box))))

(def (idwr-mesh-actor-call hdl (op : :symbol) . args)
  (let ((mu      (vector-ref hdl 0))
        (cv      (vector-ref hdl 1))
        (qbox    (vector-ref hdl 2))
        (run-box (vector-ref hdl 4))
        (cell    (%make-reply-cell)))
    (let ((enqueued?
           (with-owned-mutex-wait mu
             (if (unbox run-box)
               (begin
                 (set-box! qbox (append (unbox qbox) (list (list op args cell))))
                 (%cv-signal! cv)
                 #t)
               #f))))
      (unless enqueued?
        (%reply-deliver! cell #f (Error "idwr-mesh-actor-stopped")))
      (%reply-await! cell))))

(def (stop-idwr-mesh-actor! hdl)
  (let ((res (idwr-mesh-actor-call hdl 'stop)))
    (with-catch void (lambda () (thread-join! (vector-ref hdl 3))))
    res))

;;; =========================================================================
;;; 3. Real C11 Compiler Execution Oracle (`clang -fsyntax-only -Wall -Werror`)
;;; =========================================================================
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
    (string-append prefix "_" (number->string (##os-getpid)) "_"
                   (number->string n) "_" (number->string ci) ".c")))

;; Creates a genuine `OracleVerifierEngine.` that compiles each candidate's C11 source
;; with real `/usr/bin/clang -fsyntax-only -Wall -Werror -std=c11` and emits a structured
;; symbolic conflict tag on failure so `AscentCdclCriticEngine.` drives CDCL backjumping!
(def (make-clang-syntax-verifier-engine eid cand-source-fn
                                        clang-path: (cbin : :string := "/usr/bin/clang")
                                        tmp-prefix: (tpre : :string := "/tmp/kont_p18_clang_cand"))
  (make-verifier-engine
    eid
    (lambda (_self _child ci _probs prov)
      (let* ((src  (cand-source-fn ci prov))
             (path (%next-clang-tmp-path tpre ci)))
        (try
          (call-with-output-file path (lambda (p) (display src p)))
          (let* ((proc (open-process (list path: cbin
                                           arguments: (list "-fsyntax-only" "-Wall" "-Werror" "-std=c11" path)
                                           stderr-redirection: #t)))
                 (out  (%read-all-string proc))
                 (st   (process-status proc)))
            (close-port proc)
            (if (fx= st 0)
              (values #t 'clang-c11-clean)
              (values #f (%classify-clang-stderr out))))
          (finally (when (file-exists? path) (delete-file path))))))))
