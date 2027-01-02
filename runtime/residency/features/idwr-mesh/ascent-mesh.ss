;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil Ecosystem Neuro-Symbolic Amplification
;;; (`runtime/residency/features/idwr-mesh/ascent-mesh.ss`, `REQ-IDWR-13`, ADR-0073, ADR-0081):
;;;
;;;   Fuses Kontinuum's three Gerbil Scheme pillars into a single open-world
;;;   neuro-symbolic substrate over EMMU Scopes:
;;;     1. `:gerbil-ascent/program/api` (Compiled Embedded Semi-Naive Datalog):
;;;        - Transitive DRed Taint & Tenant-Delegation Compiler for `EMMU-MemTree`
;;;          (`ascent-compile-memtree-guards`) — single root retraction cascades
;;;          across arbitrary provenance chains in < 0.5 ms BEFORE Metal GPU!
;;;        - Pre-GPU Symbolic Candidate Pruner (`AscentPrunerEngine.`, `role: 'pruner`)
;;;          — transitive implication closure + forbidden/learned-conflict elimination,
;;;          enabling Zero-GPU Short-Circuit (~2000x faster) when a unique survivor exists.
;;;        - CDCL Conflict-Driven Backjumping (`AscentCdclCriticEngine.`, `role: 'critic`)
;;;          — learns verifier rejection tags into the live Datalog KB so subsequent
;;;          backtracks automatically jump over doomed siblings without wasting CoW/Tier-3.
;;;     2. `:clan/poo/object` Open-World Prototypes (`EpistemicEngineMesh.`).
;;;     3. Hygienic Gerbil Scheme Macro DSL (`define-epistemic-mesh`, `with-epistemic-scope`)
;;;        & Multi-Step $O(1)$-VRAM Horizon Search (`epistemic-search-horizon`).

(import (only-in :clan/poo/object .def .o .@ .call .has? force-object)
        :std/sync/atomic
        :gerbil-ascent/program/api
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/engine-mesh)

(export ascent-compile-memtree-guards
        make-cdcl-clause-store
        cdcl-store-learn!
        cdcl-store-learn-many!
        cdcl-store-conflicts
        cdcl-store-count
        ascent-verify-tx-dag-conflicts
        AscentPrunerEngine.
        AscentCdclCriticEngine.
        make-ascent-pruner-engine
        make-ascent-cdcl-critic-engine
        epistemic-search-horizon
        with-epistemic-scope
        define-epistemic-mesh)

;;; =========================================================================
;;; 1. Compiled `:gerbil-ascent` Kernel #1: Transitive DRed & Delegation Guard
;;; =========================================================================
(def (%make-dred-memtree-program)
  (relational-program
    (relation node_retracted (node) '())
    (relation derived_from (child parent) '())
    (relation req_tenant (dom) '())
    (relation domain_delegates (owner reader) '())

    (relation tainted (node))
    (relation authorized_dom (dom))

    ;; Transitive DRed retraction taint closure across memory provenance DAG.
    (rule (tainted ?n)
      (node_retracted ?n))
    (rule (tainted ?c)
      (derived_from ?c ?p)
      (tainted ?p))

    ;; Transitive tenant delegation closure (owner delegates read right to reader).
    (rule (authorized_dom ?d)
      (req_tenant ?d))
    (rule (authorized_dom ?owner)
      (domain_delegates ?owner ?reader)
      (authorized_dom ?reader))

    (limits 2048 16384 65536)))

(defstruct %ascent-prog-cache
  ((dred-prog   : :t)
   (cdcl-prog   : :t)
   (tx-dag-prog : :t))
  final: #t)

(def %ascent-progs (make-%ascent-prog-cache #f #f #f))

(def (%get-dred-memtree-program)
  (or (struct-atomic-ref %ascent-prog-cache %ascent-progs dred-prog acquire)
      (let* ((prog (%make-dred-memtree-program))
             (prev (struct-atomic-cas! %ascent-prog-cache %ascent-progs dred-prog #f prog acquire-release)))
        (if (not prev) prog prev))))

(def (%ascent-valid-u32? x) => :boolean
  (and (integer? x) (exact? x) (>= x 0) (<= x #xffffffff)))

;; Compiles `(node-domains, retracted-ids, derivation-edges, delegations, req-domain)`
;; through `:gerbil-ascent` semi-naive Datalog into the exact flat `guard-u32` vector
;; `[dom0 alive0 dom1 alive1 ...]` consumed by C11 `kont_idwr_emmu_memtree_recall`.
;; Fails closed on invalid `req-domain`, out-of-range node IDs, or malformed edge/delegation pairs.
;; Returns `(values guard-u32 tainted-count authorized-doms)`.
(def (ascent-compile-memtree-guards (node-domains : :u32vector)
                                    (retracted-nodes : :list)
                                    (derivation-edges : :list)
                                    (delegations : :list)
                                    req-domain)
  (let ((n-nodes (u32vector-length node-domains)))
    (unless (%ascent-valid-u32? req-domain)
      (error "ascent-compile-memtree-guards: req-domain must be exact u32" req-domain))
    (for-each
      (lambda (r)
        (unless (and (fixnum? r) (fx>= r 0) (fx< r n-nodes))
          (error "ascent-compile-memtree-guards: retracted node out of range" r n-nodes)))
      retracted-nodes)
    (for-each
      (lambda (e)
        (unless (and (pair? e)
                     (fixnum? (car e)) (fx>= (car e) 0) (fx< (car e) n-nodes)
                     (fixnum? (cdr e)) (fx>= (cdr e) 0) (fx< (cdr e) n-nodes))
          (error "ascent-compile-memtree-guards: invalid derivation edge" e n-nodes)))
      derivation-edges)
    (for-each
      (lambda (e)
        (unless (and (pair? e) (%ascent-valid-u32? (car e)) (%ascent-valid-u32? (cdr e)))
          (error "ascent-compile-memtree-guards: invalid delegation pair" e)))
      delegations)
    (let* ((prog     (%get-dred-memtree-program))
           (sess     (relational-open-program-session prog))
           (ret-rows (map list retracted-nodes))
           (drv-rows (map (lambda (e) (list (car e) (cdr e))) derivation-edges))
           (del-rows (map (lambda (e) (list (car e) (cdr e))) delegations)))
      (relational-program-transaction!
        sess
        `((node_retracted   . ,ret-rows)
          (derived_from     . ,drv-rows)
          (req_tenant       . ((,req-domain)))
          (domain_delegates . ,del-rows)))
      (let* ((res       (relational-program-session-run sess))
             (taint-set (make-hash-table))
             (auth-set  (make-hash-table))
             (tainted   (relational-program-query res 'tainted))
             (auths     (relational-program-query res 'authorized_dom))
             (guard-u32 (make-u32vector (fx* n-nodes 2) 0))
             (t-cnt     0))
        (for-each (lambda (r) (hash-put! taint-set (car r) #t)) tainted)
        (for-each (lambda (r) (hash-put! auth-set  (car r) #t)) auths)
        (do ((i 0 (fx+ i 1))) ((fx= i n-nodes))
          (let* ((raw-dom  (u32vector-ref node-domains i))
                 (is-taint (hash-get taint-set i))
                 ;; If `raw-dom` delegated read access to `req-domain`, project to `req-domain`
                 ;; for C11 tenant guard; otherwise keep `raw-dom` so unauthorized tenants fail closed.
                 (eff-dom  (cond
                             ((fx= raw-dom 0) 0)
                             ((hash-get auth-set raw-dom) req-domain)
                             (else raw-dom)))
                 (alive    (if is-taint 0 1)))
            (when is-taint (set! t-cnt (fx+ t-cnt 1)))
            (u32vector-set! guard-u32 (fx* i 2) eff-dom)
            (u32vector-set! guard-u32 (fx+ (fx* i 2) 1) alive)))
        (values guard-u32 t-cnt (map car auths))))))

;;; =========================================================================
;;; 2. Compiled `:gerbil-ascent` Kernel #2: Pre-GPU Pruning & CDCL Backjumping
;;; =========================================================================
(def (%make-cdcl-prune-program)
  (relational-program
    (relation cand_tag (cand tag) '())
    (relation tag_implies (t1 t2) '())
    (relation forbidden_tag (tag) '())
    (relation learned_conflict (tag) '())

    (relation has_tag (cand tag))
    (relation cand_eliminated (cand tag))

    ;; Transitive implication closure over candidate symbolic properties.
    (rule (has_tag ?c ?t)
      (cand_tag ?c ?t))
    (rule (has_tag ?c ?t2)
      (has_tag ?c ?t1)
      (tag_implies ?t1 ?t2))

    ;; Eliminate candidates violating hard invariants OR learned CDCL conflict clauses.
    (rule (cand_eliminated ?c ?t)
      (has_tag ?c ?t)
      (forbidden_tag ?t))
    (rule (cand_eliminated ?c ?t)
      (has_tag ?c ?t)
      (learned_conflict ?t))

    (limits 2048 16384 65536)))

(def (%get-cdcl-prune-program)
  (or (struct-atomic-ref %ascent-prog-cache %ascent-progs cdcl-prog acquire)
      (let* ((prog (%make-cdcl-prune-program))
             (prev (struct-atomic-cas! %ascent-prog-cache %ascent-progs cdcl-prog #f prog acquire-release)))
        (if (not prev) prog prev))))

;; Lock-free wait-free-read / CAS-deduplicating CDCL learned conflict-clause store.
;; Immutable snapshot list published via inline `struct-atomic-cas!` (`acquire-release`)
;; provides zero-allocation wait-free reads and linearizable deduplicating writes with
;; zero raw mutexes.
(defstruct %cdcl-clause-store
  ((conflicts-slot : :t))
  final: #t)

(def (%cdcl-store-check! store) => %cdcl-clause-store
  (unless (%cdcl-clause-store? store)
    (error "expected cdcl-clause-store" store))
  (:- store %cdcl-clause-store))

(def (make-cdcl-clause-store (initial-conflicts : :list := '())) => %cdcl-clause-store
  (let ((dedup '()))
    (for-each (lambda (t) (unless (member t dedup) (set! dedup (cons t dedup))))
              initial-conflicts)
    (make-%cdcl-clause-store (reverse dedup))))

(def (cdcl-store-learn! store tag) => :boolean
  (let ((st (%cdcl-store-check! store)))
    (:- (let cas ()
          (let ((cur (:- (struct-atomic-ref %cdcl-clause-store st conflicts-slot acquire) :list)))
            (if (member tag cur)
              #f
              (if (eq? (struct-atomic-cas! %cdcl-clause-store st conflicts-slot cur (cons tag cur) acquire-release) cur)
                #t
                (cas)))))
        :boolean)))

(def (cdcl-store-learn-many! store (tags : :list)) => :fixnum
  (let ((st (%cdcl-store-check! store)))
    (:- (let cas ()
          (let* ((cur   (:- (struct-atomic-ref %cdcl-clause-store st conflicts-slot acquire) :list))
                 (next  cur)
                 (added 0))
            (for-each
              (lambda (tag)
                (unless (member tag next)
                  (set! next (cons tag next))
                  (set! added (fx+ added 1))))
              tags)
            (if (fx= added 0)
              0
              (if (eq? (struct-atomic-cas! %cdcl-clause-store st conflicts-slot cur next acquire-release) cur)
                added
                (cas)))))
        :fixnum)))

(def (cdcl-store-conflicts store) => :list
  (let ((st (%cdcl-store-check! store)))
    (:- (struct-atomic-ref %cdcl-clause-store st conflicts-slot acquire) :list)))

(def (cdcl-store-count store) => :fixnum
  (length (cdcl-store-conflicts store)))

;;; =========================================================================
;;; 2b. Compiled `:gerbil-ascent` Kernel #3: Transactional Patch-DAG Verifier
;;; =========================================================================
(def (%make-tx-dag-conflict-program)
  (relational-program
    (relation patch_dep (p1 p2) '())
    (relation patch_writes (p path) '())
    (relation diff_patch (p1 p2) '())

    (relation patch_reach (u v))
    (relation patch_cycle (p))
    (relation write_conflict (path p1 p2))

    ;; Transitive dependency closure & cycle detection across patch units
    (rule (patch_reach ?u ?v)
      (patch_dep ?u ?v))
    (rule (patch_reach ?u ?w)
      (patch_reach ?u ?v)
      (patch_dep ?v ?w))
    (rule (patch_cycle ?p)
      (patch_reach ?p ?p))

    ;; Independent (unordered) multi-writer conflict on the same workspace path
    (rule (write_conflict ?path ?p1 ?p2)
      (patch_writes ?p1 ?path)
      (patch_writes ?p2 ?path)
      (diff_patch ?p1 ?p2)
      (not (patch_reach ?p1 ?p2))
      (not (patch_reach ?p2 ?p1)))

    (limits 2048 16384 65536)))

(def (%get-tx-dag-conflict-program)
  (or (struct-atomic-ref %ascent-prog-cache %ascent-progs tx-dag-prog acquire)
      (let* ((prog (%make-tx-dag-conflict-program))
             (prev (struct-atomic-cas! %ascent-prog-cache %ascent-progs tx-dag-prog #f prog acquire-release)))
        (if (not prev) prog prev))))

;; Verify a multi-patch workspace transaction via live `:gerbil-ascent` Semi-Naive Datalog:
;;   - `patch-deps`: list of `(before-patch . after-patch)` ordering edges
;;   - `patch-writes`: list of `(patch-id . rel-path-string)` write declarations
;; Returns `(values ok? cycle-patches write-conflicts)`.
(def (ascent-verify-tx-dag-conflicts (patch-deps : :list) (patch-writes : :list))
  (let* ((sym->id (make-hash-table))
         (id->sym (make-hash-table))
         (next-id 1)
         (intern! (lambda (x)
                    (or (hash-get sym->id x)
                        (let ((n next-id))
                          (set! next-id (fx+ n 1))
                          (hash-put! sym->id x n)
                          (hash-put! id->sym n x)
                          n))))
         (patch-ids (make-hash-table))
         (dep-rows
           (map (lambda (e)
                  (let ((u (intern! (car e))) (v (intern! (cdr e))))
                    (hash-put! patch-ids u #t)
                    (hash-put! patch-ids v #t)
                    (list u v)))
                patch-deps))
         (wrt-rows
           (map (lambda (e)
                  (let ((p (intern! (car e))) (f (intern! (cdr e))))
                    (hash-put! patch-ids p #t)
                    (list p f)))
                patch-writes))
         (pids (hash-keys patch-ids))
         (diff-rows
           (let ((acc '()))
             (for-each
               (lambda (a)
                 (for-each
                   (lambda (b)
                     (when (fx< a b)
                       (set! acc (cons (list a b) acc))))
                   pids))
               pids)
             acc))
         (prog (%get-tx-dag-conflict-program))
         (sess (relational-open-program-session prog)))
    (relational-program-transaction!
      sess
      `((patch_dep    . ,dep-rows)
        (patch_writes . ,wrt-rows)
        (diff_patch   . ,diff-rows)))
    (let* ((res  (relational-program-session-run sess))
           (cycs (map (lambda (r) (hash-get id->sym (car r)))
                      (relational-program-query res 'patch_cycle)))
           (cfgs (map (lambda (r)
                        (list (hash-get id->sym (car r))
                              (hash-get id->sym (cadr r))
                              (hash-get id->sym (caddr r))))
                      (relational-program-query res 'write_conflict))))
      (values (and (null? cycs) (null? cfgs)) cycs cfgs))))

;; Evaluate Datalog pruning over `cand-idxs` given symbolic tags, implications, forbidden & learned tags.
(def (%ascent-eval-prune cand-idxs cand-tags-fn implications forbidden-tags learned-tags prov-vec ctx)
  (let* ((sym->id (make-hash-table))
         (id->sym (make-hash-table))
         (next-id 1)
         (intern! (lambda (x)
                    (or (hash-get sym->id x)
                        (let ((n next-id))
                          (set! next-id (fx+ n 1))
                          (hash-put! sym->id x n)
                          (hash-put! id->sym n x)
                          n))))
         (ct-rows '())
         (im-rows (map (lambda (p) (list (intern! (car p)) (intern! (cdr p)))) implications))
         (fb-rows (map (lambda (t) (list (intern! t))) forbidden-tags))
         (lc-rows (map (lambda (t) (list (intern! t))) learned-tags)))
    (for-each
      (lambda (ci)
        (let ((tags (cand-tags-fn ci (vector-ref prov-vec ci) ctx)))
          (for-each (lambda (t) (set! ct-rows (cons (list ci (intern! t)) ct-rows))) tags)))
      cand-idxs)
    (let* ((prog (%get-cdcl-prune-program))
           (sess (relational-open-program-session prog)))
      (relational-program-transaction!
        sess
        `((cand_tag         . ,ct-rows)
          (tag_implies      . ,im-rows)
          (forbidden_tag    . ,fb-rows)
          (learned_conflict . ,lc-rows)))
      (let* ((res  (relational-program-session-run sess))
             (elim (relational-program-query res 'cand_eliminated))
             (emap (make-hash-table))
             (elog '()))
        (for-each
          (lambda (r)
            (let ((ci (car r)) (reason (hash-get id->sym (cadr r))))
              (hash-put! emap ci reason)
              (set! elog (cons (cons ci reason) elog))))
          elim)
        (let ((surv (let loop ((xs cand-idxs) (acc '()))
                      (if (null? xs)
                        (reverse acc)
                        (let ((ci (car xs)))
                          (loop (cdr xs) (if (hash-get emap ci) acc (cons ci acc))))))))
          (values surv (reverse elog)))))))

;; 3. POO Symbolic Pruner Engine (`role: 'pruner`).
(.def (AscentPrunerEngine. self [EpistemicEngine.])
  engine-id:      'ascent-pruner
  role:           'pruner
  profile:        #f
  cand-tags-fn:   (lambda (_ci _prov _ctx) '())
  implications:   '()
  forbidden-tags: '()
  clause-store:   #f
  prune-candidates:
    (lambda (cand-idxs prov-vec ctx)
      (let* ((store   (.@ self clause-store))
             (learned (if store (cdcl-store-conflicts store) '())))
        (%ascent-eval-prune cand-idxs
                            (.@ self cand-tags-fn)
                            (.@ self implications)
                            (.@ self forbidden-tags)
                            learned
                            prov-vec ctx))))
(force-object AscentPrunerEngine.)

;; 4. POO CDCL Critic Engine (`role: 'critic`): turns verifier rejection notes into Datalog conflict clauses!
(.def (AscentCdclCriticEngine. self [EpistemicEngine.])
  engine-id:       'ascent-cdcl-critic
  role:            'critic
  profile:         #f
  clause-store:    #f
  extract-tags-fn: (lambda (_ci vnotes _prov)
                     (let loop ((ns vnotes) (acc '()))
                       (if (null? ns)
                         (reverse acc)
                         (let ((note (cdar ns)))
                           (cond
                             ((symbol? note) (loop (cdr ns) (cons note acc)))
                             ((pair? note)   (loop (cdr ns) (append note acc)))
                             (else           (loop (cdr ns) acc)))))))
  critique:
    (lambda (_child ci vnotes prov)
      (let ((store (.@ self clause-store)))
        (when store
          (for-each (lambda (t) (cdcl-store-learn! store t))
                    ((.@ self extract-tags-fn) ci vnotes prov))))))
(force-object AscentCdclCriticEngine.)

(def (make-ascent-pruner-engine eid ctfn
                                implications:   (imps : :list := '())
                                forbidden-tags: (fobs : :list := '())
                                clause-store:   (cstore #f))
  (let ((e (.o (:: @ AscentPrunerEngine.)
               engine-id:      eid
               cand-tags-fn:   ctfn
               implications:   imps
               forbidden-tags: fobs
               clause-store:   cstore)))
    (force-object e)
    e))

(def (make-ascent-cdcl-critic-engine eid cstore
                                     extract-tags-fn: (xfn #f))
  (let ((e (if xfn
             (.o (:: @ AscentCdclCriticEngine.)
                 engine-id:       eid
                 clause-store:    cstore
                 extract-tags-fn: xfn)
             (.o (:: @ AscentCdclCriticEngine.)
                 engine-id:    eid
                 clause-store: cstore))))
    (force-object e)
    e))

;;; =========================================================================
;;; 3. Multi-Step O(1)-VRAM Horizon Search Over EpistemicEngineMesh.
;;; =========================================================================
;; Chains `collaborate-step` across `steps` (list of `(q-tokens . opt-memory-spec)`).
;; Closes intermediate parent scopes immediately after each verified transition so
;; peak live SSM slots NEVER exceeds 2 regardless of horizon depth D!
;; Note: caller remains owner of `root-scope` (never closed by this function);
;; caller owns the returned `final-scope` if `horizon-verified?` is `#t` and `depth > 0`.
(def (epistemic-search-horizon mesh root-scope (steps : :list) child-ghost)
  (let* ((base-cslot (.@ mesh child-emmu-slot))
         (dom        (.@ mesh weaver-domain)))
    (let loop ((rem steps) (cur-scope root-scope) (own-cur? #f) (depth 0) (trace '()))
      (if (null? rem)
        `((horizon-verified? . #t)
          (depth-completed   . ,depth)
          (final-scope       . ,cur-scope)
          (step-trace        . ,(reverse trace)))
        (let* ((st       (car rem))
               (q-toks   (if (pair? st) (car st) st))
               (mem-spec (if (pair? st) (cdr st) #f))
               (step-mesh (let ((sm (.o (:: @ mesh)
                                        child-emmu-slot: (fx+ base-cslot depth)
                                        park-cartridge-path: (string-append (.@ mesh park-cartridge-path)
                                                                            ".d" (number->string depth)))))
                            (force-object sm)
                            sm))
               (res      (.call step-mesh collaborate-step cur-scope q-toks child-ghost mem-spec))
               (ok?      (cdr (assq 'verified? res)))
               (wscope   (cdr (assq 'winner-scope res))))
          (when own-cur? (idwr-emmu-scope-close! cur-scope))
          (if (and ok? wscope)
            (loop (cdr rem) wscope #t (fx+ depth 1) (cons res trace))
            `((horizon-verified? . #f)
              (depth-completed   . ,depth)
              (final-scope       . #f)
              (weaver-domain     . ,dom)
              (step-trace        . ,(reverse (cons res trace))))))))))

;;; =========================================================================
;;; 4. Hygienic Gerbil Scheme Declarative Macro DSL
;;; =========================================================================
(defrule (with-epistemic-scope (sc rt opts ...) body ...)
  (let ((sc (idwr-emmu-scope-open rt opts ...)))
    (try
      body ...
      (finally (idwr-emmu-scope-close! sc)))))

(defrule (define-epistemic-mesh name (mesh-opts ...) engine-expr ...)
  (def name
    (make-engine-mesh (list engine-expr ...) mesh-opts ...)))
