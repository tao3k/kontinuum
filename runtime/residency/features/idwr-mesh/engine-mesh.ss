;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Open-World Gerbil-POO Epistemic Engine Mesh
;;; (`runtime/residency/features/idwr-mesh/engine-mesh.ss`, `REQ-IDWR-11..12`, ADR-0013, ADR-0081):
;;;
;;;   Composes an arbitrary N-engine heterogeneous mesh of POO `EpistemicEngine.`
;;;   prototypes collaborating over shared EMMU Scopes (NO fixed 2-engine topology,
;;;   NO model-name hardcoding, open-world extensible `role:` dispatch):
;;;     - `EpistemicEngine.` — base prototype for any participant (`role:`, `engine-id:`, `profile:`).
;;;     - `ModelProposerEngine.` — `role: 'proposer`; parameterized by ANY `ModelProfile.`
;;;       (`Qwen4MoeModelProfile.`, `Gemma4Moe26BModelProfile.`, `OpenJev4bDecisionProfile.`, ...).
;;;       Multiple heterogeneous proposers can co-exist in one mesh with per-candidate provenance.
;;;     - `IdwrEvaluatorEngine.` — `role: 'evaluator`; Zero-Decode S_K-equivariant `EMMU ForkStar`
;;;       / `EMMU-HDS` scorer (1..N evaluators compose by calibrated probability aggregation).
;;;     - `MemTreeRetrieverEngine.` — `role: 'retriever`; tenant-isolated & DRed-safe O(log M)
;;;       `EMMU-MemTree` episodic context retrieval.
;;;     - `OracleVerifierEngine.` — `role: 'verifier`; pluggable execution/formal/symbolic oracle
;;;       (compiler, CBMC, Lean, SysML, test sandbox, or model critic; 0..N compose fail-closed).
;;;     - Custom roles (`'critic`, `'repairer`, `'planner`, ...) plug directly into `EpistemicEngineMesh.`.

(import (only-in :clan/poo/object .def .o .@ .call .has? force-object)
        (only-in :tao3k/kontinuum/std/ops/runtime-paths runtime-scratch-path)
        :tao3k/kontinuum/profiles/inference/openjev-compact
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-delete-file host-storage-file-exists?)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-make host-thread-start!))

(export EpistemicEngine.
        ModelProposerEngine.
        IdwrEvaluatorEngine.
        MemTreeRetrieverEngine.
        OracleVerifierEngine.
        EpistemicEngineMesh.
        make-proposer-engine
        make-evaluator-engine
        make-retriever-engine
        make-verifier-engine
        make-engine-mesh)

(defrule (%slot-or obj key default)
  (if (.has? obj key) (.@ obj key) default))

;; 1. Open-world base prototype for any engine participating in an EMMU Scope mesh.
(.def (EpistemicEngine. self [])
  engine-id: 'epistemic-engine
  role:      'custom
  profile:   #f
  profile-meta:
    (lambda ()
      (let ((mp (.@ self profile)))
        (if mp
          `((engine-id    . ,(.@ self engine-id))
            (role         . ,(.@ self role))
            (profile-id   . ,(%slot-or mp profile-id 'unknown-profile))
            (family       . ,(%slot-or mp family (%slot-or mp arch 'generic)))
            (state-kind   . ,(%slot-or mp state-kind 'kv-paged))
            (weight-dtype . ,(%slot-or mp weight-dtype 'mxfp4)))
          `((engine-id    . ,(.@ self engine-id))
            (role         . ,(.@ self role))
            (profile-id   . symbolic-oracle))))))
(force-object EpistemicEngine.)

;; 2. Proposer Engine: any Inference ModelProfile plugs in via `profile:`.
(.def (ModelProposerEngine. self [EpistemicEngine.])
  engine-id:  'model-proposer
  role:       'proposer
  profile:    OpenJev4bDecisionProfile.
  propose-fn: (lambda (_self _scope _q-tokens _context)
                (error "ModelProposerEngine.: override `propose-fn:` to supply candidate continuations"))
  propose:    (lambda (scope q-tokens context)
                ((.@ self propose-fn) self scope q-tokens context)))
(force-object ModelProposerEngine.)

;; 3. Epistemic Evaluator Engine: Zero-Decode S_K-equivariant ForkStar / HDS ranker.
(.def (IdwrEvaluatorEngine. self [EpistemicEngine.])
  engine-id:        'idwr-evaluator
  role:             'evaluator
  profile:          OpenJev4bDecisionProfile.
  transport-policy: DecisionRouterTransportPolicy.
  temperature:      1.0
  rank-candidates:
    (lambda (scope req-domain q-tokens cand-flat cand-lens num-cands)
      (let-values (((ok? probs meta stats)
                    (idwr-emmu-scope-decide! scope req-domain q-tokens
                                             cand-flat cand-lens num-cands
                                             temperature: (.@ self temperature))))
        (unless ok?
          (error "IdwrEvaluatorEngine.rank-candidates failed" (.@ self engine-id) req-domain num-cands))
        (values probs meta stats))))
(force-object IdwrEvaluatorEngine.)

;; 4. Episodic Memory Retriever Engine: Tenant-Isolated & DRed-Safe O(log M) EMMU-MemTree.
(.def (MemTreeRetrieverEngine. self [EpistemicEngine.])
  engine-id:   'memtree-retriever
  role:        'retriever
  profile:     OpenJev4bDecisionProfile.
  temperature: 1.0
  recall-fn:   (lambda (self scope req-domain q-tokens spec)
                 (if (not spec)
                   #f
                   (idwr-emmu-memtree-recall!
                     scope req-domain q-tokens
                     (cdr (assq 'opt0-absent spec))
                     (cdr (assq 'meta-u32 spec))
                     (cdr (assq 'guard-u32 spec))
                     (cdr (assq 'lbl-flat spec))
                     (cdr (assq 'num-nodes spec))
                     temperature: (.@ self temperature))))
  recall:      (lambda (scope req-domain q-tokens spec)
                 ((.@ self recall-fn) self scope req-domain q-tokens spec)))
(force-object MemTreeRetrieverEngine.)

;; 5. Verifier Engine: pluggable execution / formal / symbolic oracle (0..N compose fail-closed).
(.def (OracleVerifierEngine. self [EpistemicEngine.])
  engine-id:        'oracle-verifier
  role:             'verifier
  profile:          #f
  oracle-fn:        (lambda (_self _child-scope _cand-idx _probs _prov)
                      (values #t #f))
  verify-candidate: (lambda (child-scope cand-idx probs prov)
                      ((.@ self oracle-fn) self child-scope cand-idx probs prov)))
(force-object OracleVerifierEngine.)

;; Pure-Scheme deterministic descending sort by f32vector score (zero external stdlib deps).
(def (%sort-indices-desc (probs : :f32vector) (k : :fixnum)) => :list
  (def (insert-idx idx sorted)
    (if (null? sorted)
      (list idx)
      (let ((h (car sorted)))
        (if (> (f32vector-ref probs idx) (f32vector-ref probs h))
          (cons idx sorted)
          (cons h (insert-idx idx (cdr sorted)))))))
  (let loop ((i 0) (acc '()))
    (if (fx= i k) acc (loop (fx+ i 1) (insert-idx i acc)))))

(def (%slice-cand-tokens (cand-flat : :s32vector) (cand-lens : :u32vector) (idx : :fixnum)) => :s32vector
  (let ((off (let loop ((i 0) (acc 0))
               (if (fx= i idx) acc (loop (fx+ i 1) (fx+ acc (u32vector-ref cand-lens i))))))
        (len (u32vector-ref cand-lens idx)))
    (let ((out (make-s32vector len 0)))
      (do ((j 0 (fx+ j 1))) ((fx= j len) out)
        (s32vector-set! out j (s32vector-ref cand-flat (fx+ off j)))))))

(def (%concat-s32 (a : :s32vector) (b : :s32vector)) => :s32vector
  (let* ((na (s32vector-length a))
         (nb (s32vector-length b))
         (out (make-s32vector (fx+ na nb) 0)))
    (do ((i 0 (fx+ i 1))) ((fx= i na))
      (s32vector-set! out i (s32vector-ref a i)))
    (do ((j 0 (fx+ j 1))) ((fx= j nb) out)
      (s32vector-set! out (fx+ na j) (s32vector-ref b j)))))

;; Deterministic roster-ordered parallel map over Gambit Actor-Fanout OS threads (`-:pN`).
(def (%fanout-ordered-map (parallel? : :boolean) (fn : :procedure) (xs : :list)) => :list
  (let ((n (length xs)))
    (if (or (not parallel?) (fx<= n 1))
      (map fn xs)
      (let* ((results (make-vector n #f))
             (errors  (make-vector n #f))
             (threads
              (let loop ((rem xs) (i 0) (acc '()))
                (if (null? rem)
                  (reverse acc)
                  (let ((item (car rem)) (idx i))
                    (let ((th (host-thread-make
                                (lambda ()
                                  (with-catch
                                    (lambda (e) (vector-set! errors idx e))
                                    (lambda () (vector-set! results idx (fn item)))))
                                (list 'idwr-fanout-worker idx))))
                      (host-thread-start! th)
                      (loop (cdr rem) (fx+ i 1) (cons th acc))))))))
        (for-each host-thread-join! threads)
        (do ((i 0 (fx+ i 1))) ((fx= i n))
          (let ((err (vector-ref errors i)))
            (when err (raise err))))
        (vector->list results)))))

;; Merge candidate proposals from 1..N heterogeneous Proposer engines with provenance tracking.
(def (%merge-proposals proposers scope q-tokens context (parallel? : :boolean := #f))
  (let* ((raw-list (%fanout-ordered-map
                     parallel?
                     (lambda (eng)
                       (let-values (((cf cl nk) (.call eng propose scope q-tokens context)))
                         (list cf cl nk (.call eng profile-meta))))
                     proposers))
         (tot-toks (let loop ((rs raw-list) (acc 0))
                     (if (null? rs) acc (loop (cdr rs) (fx+ acc (s32vector-length (caar rs)))))))
         (tot-k    (let loop ((rs raw-list) (acc 0))
                     (if (null? rs) acc (loop (cdr rs) (fx+ acc (caddar rs))))))
         (flat     (make-s32vector tot-toks 0))
         (lens     (make-u32vector tot-k 0))
         (pvec     (make-vector tot-k #f)))
    (let copy-chunks ((rs raw-list) (toff 0) (koff 0))
      (if (null? rs)
        (values flat lens tot-k pvec)
        (let* ((entry (car rs))
               (c (car entry)) (l (cadr entry)) (meta (cadddr entry))
               (cn (s32vector-length c)) (kn (u32vector-length l)))
          (do ((i 0 (fx+ i 1))) ((fx= i cn))
            (s32vector-set! flat (fx+ toff i) (s32vector-ref c i)))
          (do ((j 0 (fx+ j 1))) ((fx= j kn))
            (u32vector-set! lens (fx+ koff j) (u32vector-ref l j))
            (vector-set! pvec (fx+ koff j) meta))
          (copy-chunks (cdr rs) (fx+ toff cn) (fx+ koff kn)))))))

;; Aggregate calibrated probabilities across 0..N Evaluator engines.
(def (%evaluate-pool evaluators scope dom q-tokens cand-flat cand-lens num-cands)
  (if (null? evaluators)
    (let ((u (make-f32vector num-cands (if (fx> num-cands 0) (/ 1.0 num-cands) 0.0))))
      u)
    (let ((acc (make-f32vector num-cands 0.0))
          (ne  (length evaluators)))
      (for-each
        (lambda (ev)
          (let-values (((ps _meta _stats)
                        (.call ev rank-candidates scope dom q-tokens cand-flat cand-lens num-cands)))
            (do ((i 0 (fx+ i 1))) ((fx= i num-cands))
              (f32vector-set! acc i (+ (f32vector-ref acc i) (f32vector-ref ps i))))))
        evaluators)
      (when (fx> ne 1)
        (let ((inv (/ 1.0 ne)))
          (do ((i 0 (fx+ i 1))) ((fx= i num-cands))
            (f32vector-set! acc i (* (f32vector-ref acc i) inv)))))
      acc)))

;; Run 0..N Verifier engines fail-closed (optionally Actor-Fanout parallel with deterministic order).
(def (%run-verifiers verifiers child ci probs prov (parallel? : :boolean := #f))
  (if (and parallel? (fx> (length verifiers) 1))
    (begin
      ;; Eagerly materialize POO lazy slots before concurrent OS-thread fanout
      ;; to prevent `object changed during slot computation` races across threads.
      (for-each (lambda (v)
                  (force-object v)
                  (.@ v verify-candidate)
                  (.@ v engine-id))
                verifiers)
      (let ((outcomes (%fanout-ordered-map
                        #t
                        (lambda (v)
                          (let-values (((ok? note) (.call v verify-candidate child ci probs prov)))
                            (cons ok? (cons (.@ v engine-id) note))))
                        verifiers)))
        (let loop ((os outcomes) (all-ok? #t) (notes '()))
          (if (null? os)
            (values all-ok? (reverse notes))
            (let ((o (car os)))
              (loop (cdr os) (and all-ok? (car o)) (cons (cdr o) notes)))))))
    (let loop ((vs verifiers) (notes '()))
      (if (null? vs)
        (values #t (reverse notes))
        (let ((v (car vs)))
          (let-values (((ok? note) (.call v verify-candidate child ci probs prov)))
            (let ((entry (cons (.@ v engine-id) note)))
              (if ok?
                (loop (cdr vs) (cons entry notes))
                (values #f (reverse (cons entry notes)))))))))))

;; Compact candidate token pool to only surviving indices `surv-idxs`.
(def (%compact-candidates (cand-flat : :s32vector) (cand-lens : :u32vector) (surv-idxs : :list))
  (let* ((k-surv (length surv-idxs))
         (sub-lens (make-u32vector k-surv 0))
         (tot-toks (let loop ((xs surv-idxs) (i 0) (acc 0))
                     (if (null? xs) acc
                       (let ((ln (u32vector-ref cand-lens (car xs))))
                         (u32vector-set! sub-lens i ln)
                         (loop (cdr xs) (fx+ i 1) (fx+ acc ln))))))
         (sub-flat (make-s32vector tot-toks 0)))
    (let loop ((xs surv-idxs) (dst 0))
      (if (null? xs)
        (values sub-flat sub-lens k-surv)
        (let* ((slice (%slice-cand-tokens cand-flat cand-lens (car xs)))
               (n (s32vector-length slice)))
          (do ((j 0 (fx+ j 1))) ((fx= j n))
            (s32vector-set! sub-flat (fx+ dst j) (s32vector-ref slice j)))
          (loop (cdr xs) (fx+ dst n)))))))

;; Run 0..N Pruner engines over candidate indices before GPU evaluation.
(def (%run-pruners pruners num-cands prov-vec ctx)
  (let ((init-idxs (let loop ((i 0) (acc '()))
                     (if (fx= i num-cands) (reverse acc) (loop (fx+ i 1) (cons i acc))))))
    (let loop ((ps pruners) (surv init-idxs) (elim-log '()))
      (if (or (null? ps) (null? surv))
        (values surv (reverse elim-log))
        (let ((pr (car ps)))
          (let-values (((next-surv log) (.call pr prune-candidates surv prov-vec ctx)))
            (loop (cdr ps) next-surv (append log elim-log))))))))

;; Query 0..N Pruner engines for CDCL conflict-driven backjumping on remaining candidates.
(def (%cdcl-filter-remaining pruners rem prov-vec ctx)
  (if (or (null? pruners) (null? rem))
    (values rem 0)
    (let loop ((ps pruners) (cur rem) (skipped 0))
      (if (or (null? ps) (null? cur))
        (values cur skipped)
        (let ((pr (car ps)))
          (if (.has? pr prune-candidates)
            (let-values (((next-cur _log) (.call pr prune-candidates cur prov-vec ctx)))
              (loop (cdr ps) next-cur (fx+ skipped (fx- (length cur) (length next-cur)))))
            (loop (cdr ps) cur skipped)))))))

;; Sort subset `surv-idxs` descending by full-pool `probs`.
(def (%sort-subset-desc (probs : :f32vector) (surv-idxs : :list)) => :list
  (def (ins idx sorted)
    (if (null? sorted)
      (list idx)
      (let ((h (car sorted)))
        (if (> (f32vector-ref probs idx) (f32vector-ref probs h))
          (cons idx sorted)
          (cons h (ins idx (cdr sorted)))))))
  (let loop ((xs surv-idxs) (acc '()))
    (if (null? xs) acc (loop (cdr xs) (ins (car xs) acc)))))

;; 6. Open-World N-Engine Epistemic Collaboration Mesh over EMMU Scopes.
(.def (EpistemicEngineMesh. self [])
  engines:             '()
  weaver-domain:       42
  child-emmu-slot:     1
  max-ssm-slots:       2
  max-backtracks:      3
  parallel-fanout?:       #f
  park-cartridge-path: (runtime-scratch-path "kont_engine_mesh_parent.emmu")
  engines-by-role:
    (lambda (target-role)
      (let loop ((es (.@ self engines)) (acc '()))
        (if (null? es)
          (reverse acc)
          (let ((e (car es)))
            (loop (cdr es) (if (eq? (.@ e role) target-role) (cons e acc) acc))))))
  with-engine:
    (lambda (eng)
      (let ((m (.o (:: @ self)
                   engines: (append (.@ self engines) (list eng)))))
        (force-object m)
        m))
  collaborate-step:
    (lambda (parent-scope q-tokens child-ghost (memory-spec #f))
        (let* ((dom        (.@ self weaver-domain))
               (cslot      (.@ self child-emmu-slot))
               (cpath      (.@ self park-cartridge-path))
               (max-ssm    (.@ self max-ssm-slots))
               (max-bt     (.@ self max-backtracks))
               (par-fanout?   (.@ self parallel-fanout?))
               (retrievers (.call self engines-by-role 'retriever))
               (proposers  (.call self engines-by-role 'proposer))
               (pruners    (.call self engines-by-role 'pruner))
               (evaluators (.call self engines-by-role 'evaluator))
               (verifiers  (.call self engines-by-role 'verifier))
               (critics    (.call self engines-by-role 'critic))
               (roster     (map (lambda (e) (.call e profile-meta)) (.@ self engines))))
          (unless (idwr-backtrack-budget-admitted? max-ssm max-ssm 0 max-bt 1)
            (error "REQ-IDWR-12 violated: max-ssm-slots must stay <= 2" max-ssm))
          (when (null? proposers)
            (error "EpistemicEngineMesh.: at least one 'proposer engine is required"))
          ;; Stage 1: Optional 0..N Retriever engines (tenant-isolated & DRed-safe EMMU-MemTree).
          (let* ((recalls (map (lambda (r) (.call r recall parent-scope dom q-tokens memory-spec))
                               retrievers))
                 (ctx `((recalls . ,recalls) (feedback . ()))))
            ;; Stage 2: 1..N Heterogeneous Proposer engines merge into unified candidate wave (optional Actor-Fanout).
            (let-values (((cand-flat cand-lens num-cands prov-vec)
                          (%merge-proposals proposers parent-scope q-tokens ctx par-fanout?)))
              ;; Stage 2.5: 0..N Symbolic Pruner engines eliminate illegal candidates pre-GPU (REQ-IDWR-13).
              (let-values (((surv-idxs elim-log) (%run-pruners pruners num-cands prov-vec ctx)))
                (let* ((k-surv     (length surv-idxs))
                       (pre-pruned (fx- num-cands k-surv))
                       (forced-ok  (if (fx= k-surv 1) 1 0))
                       (gpu-skip?  (or (fx= k-surv 0) (and (fx= k-surv 1) (pair? pruners)))))
                  (unless (idwr-symbolic-prune-admitted? num-cands k-surv pre-pruned 0 forced-ok (if gpu-skip? 1 0))
                    (error "REQ-IDWR-13 violated: invalid symbolic prune state" num-cands k-surv pre-pruned))
                  (if (fx= k-surv 0)
                    `((verified?       . #f)
                      (escaped?        . #t)
                      (winning-idx     . -1)
                      (winning-source  . #f)
                      (winner-scope    . #f)
                      (attempts        . 0)
                      (backtracks      . 0)
                      (pre-pruned      . ,pre-pruned)
                      (cdcl-skipped    . 0)
                      (gpu-calls       . 0)
                      (peak-ssm-slots  . ,max-ssm)
                      (engine-roster   . ,roster)
                      (recalls         . ,recalls)
                      (pruned-log      . ,elim-log)
                      (feedback-log    . ()))
                    ;; Stage 3: Zero-GPU short-circuit (k-surv==1 with pruner) OR Zero-Decode S_K ForkStar on survivors.
                    (let* ((probs (make-f32vector num-cands 0.0))
                           (gpu-calls
                            (if gpu-skip?
                              (begin (f32vector-set! probs (car surv-idxs) 1.0) 0)
                              (let-values (((sub-flat sub-lens sk)
                                            (if (fx= pre-pruned 0)
                                              (values cand-flat cand-lens num-cands)
                                              (%compact-candidates cand-flat cand-lens surv-idxs))))
                                (let ((sub-probs (%evaluate-pool evaluators parent-scope dom q-tokens
                                                                 sub-flat sub-lens sk)))
                                  (let fill ((xs surv-idxs) (j 0))
                                    (unless (null? xs)
                                      (f32vector-set! probs (car xs) (f32vector-ref sub-probs j))
                                      (fill (cdr xs) (fx+ j 1))))
                                  (length evaluators)))))
                           (ranked    (if gpu-skip? surv-idxs (%sort-subset-desc probs surv-idxs)))
                           (max-tries (min k-surv (fx+ 1 max-bt))))
                      ;; Stage 4: O(1)-VRAM CoW Fork -> Write-Once Tier-3 Park -> Verify Chain -> CDCL Backjump.
                      (let loop ((rem ranked) (attempt 0) (backtracks 0) (cdcl-sk 0)
                                 (parked? #f) (sealed? #f) (feedback '()))
                        (if (or (null? rem) (fx>= attempt max-tries))
                          (begin
                            (when (host-storage-file-exists? cpath) (host-storage-delete-file cpath))
                            `((verified?       . #f)
                              (escaped?        . #f)
                              (winning-idx     . -1)
                              (winning-source  . #f)
                              (winner-scope    . #f)
                              (attempts        . ,attempt)
                              (backtracks      . ,backtracks)
                              (pre-pruned      . ,pre-pruned)
                              (cdcl-skipped    . ,cdcl-sk)
                              (gpu-calls       . ,gpu-calls)
                              (peak-ssm-slots  . ,max-ssm)
                              (engine-roster   . ,roster)
                              (recalls         . ,recalls)
                              (pruned-log      . ,elim-log)
                              (feedback-log    . ,(reverse feedback))))
                          (let* ((ci   (car rem))
                                 (prov (vector-ref prov-vec ci)))
                            (when parked?
                              (unless (idwr-emmu-scope-recall-cartridge! parent-scope dom cpath)
                                (when (host-storage-file-exists? cpath) (host-storage-delete-file cpath))
                                (error "Tier-3 Cartridge backtrack recall failed" cpath)))
                            (let* ((child (idwr-emmu-scope-fork parent-scope cslot))
                                   (ctoks (%slice-cand-tokens cand-flat cand-lens ci))
                                   (delta (%concat-s32 q-tokens ctoks))
                                   (sig   (string->bytes (string-append "mesh-cand-" (number->string ci)))))
                              (unless (idwr-emmu-scope-publish! child sig delta child-ghost segment-role: 2)
                                (idwr-emmu-scope-close! child)
                                (when (host-storage-file-exists? cpath) (host-storage-delete-file cpath))
                                (error "Child CoW delta publish failed" ci))
                              (let-values (((passed? vnotes) (%run-verifiers verifiers child ci probs prov par-fanout?)))
                                (if passed?
                                  (begin
                                    (when (host-storage-file-exists? cpath) (host-storage-delete-file cpath))
                                    `((verified?       . #t)
                                      (escaped?        . #f)
                                      (winning-idx     . ,ci)
                                      (winning-source  . ,prov)
                                      (winner-scope    . ,child)
                                      (attempts        . ,(fx+ attempt 1))
                                      (backtracks      . ,backtracks)
                                      (pre-pruned      . ,pre-pruned)
                                      (cdcl-skipped    . ,cdcl-sk)
                                      (gpu-calls       . ,gpu-calls)
                                      (peak-ssm-slots  . ,max-ssm)
                                      (engine-roster   . ,roster)
                                      (recalls         . ,recalls)
                                      (pruned-log      . ,elim-log)
                                      (verifier-notes  . ,vnotes)
                                      (feedback-log    . ,(reverse feedback))))
                                  (begin
                                    (for-each (lambda (cr)
                                                (when (.has? cr critique)
                                                  (.call cr critique child ci vnotes prov)))
                                              critics)
                                    (idwr-emmu-scope-close! child)
                                    (let-values (((next-rem n-sk)
                                                  (%cdcl-filter-remaining pruners (cdr rem) prov-vec ctx)))
                                      (let* ((will-bt? (and (fx< (fx+ attempt 1) max-tries)
                                                            (not (null? next-rem))))
                                             (next-sealed? (or sealed? will-bt?)))
                                        (when will-bt?
                                          (if sealed?
                                            (unless (idwr-emmu-scope-repark-symbolic! parent-scope)
                                              (when (host-storage-file-exists? cpath) (host-storage-delete-file cpath))
                                              (error "Tier-3 Cartridge parent symbolic repark failed" cpath))
                                            (unless (idwr-emmu-scope-park-cartridge! parent-scope cpath verify-and-escape?: #t)
                                              (when (host-storage-file-exists? cpath) (host-storage-delete-file cpath))
                                              (error "Tier-3 Cartridge parent park failed" cpath))))
                                        (loop next-rem (fx+ attempt 1)
                                              (if will-bt? (fx+ backtracks 1) backtracks)
                                              (fx+ cdcl-sk n-sk) will-bt? next-sealed?
                                              (cons (list ci prov vnotes) feedback))))))))))))))))))))
(force-object EpistemicEngineMesh.)

(def (make-proposer-engine eid mprof pfn)
  (let ((e (.o (:: @ ModelProposerEngine.)
               engine-id:  eid
               profile:    mprof
               propose-fn: pfn)))
    (force-object e)
    e))

(def (make-evaluator-engine eid
                            decision-profile: (dp OpenJev4bDecisionProfile.)
                            temperature:      (temp : :real := 1.0))
  (let ((e (.o (:: @ IdwrEvaluatorEngine.)
               engine-id:   eid
               profile:     dp
               temperature: temp)))
    (force-object e)
    e))

(def (make-retriever-engine eid
                            decision-profile: (dp OpenJev4bDecisionProfile.)
                            temperature:      (temp : :real := 1.0))
  (let ((e (.o (:: @ MemTreeRetrieverEngine.)
               engine-id:   eid
               profile:     dp
               temperature: temp)))
    (force-object e)
    e))

(def (make-verifier-engine eid ofn)
  (let ((e (.o (:: @ OracleVerifierEngine.)
               engine-id: eid
               oracle-fn: ofn)))
    (force-object e)
    e))

(def (make-engine-mesh engs
                       weaver-domain:       (dom : :fixnum := 42)
                       child-emmu-slot:     (cslot : :fixnum := 1)
                       max-ssm-slots:       (mssm : :fixnum := 2)
                       max-backtracks:      (mbt : :fixnum := 3)
                       park-cartridge-path: (cpath : :string := (runtime-scratch-path "kont_engine_mesh_parent.emmu")))
  (let ((m (.o (:: @ EpistemicEngineMesh.)
               engines:             engs
               weaver-domain:       dom
               child-emmu-slot:     cslot
               max-ssm-slots:       mssm
               max-backtracks:      mbt
               park-cartridge-path: cpath)))
    (force-object m)
    m))
