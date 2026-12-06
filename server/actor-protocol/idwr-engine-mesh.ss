;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 15: Open-World Gerbil-POO Epistemic Engine Mesh
;;; (`server/actor-protocol/idwr-engine-mesh.ss`, `REQ-IDWR-11..12`, ADR-0013, ADR-0081):
;;;
;;;   Composes an arbitrary N-engine heterogeneous mesh of POO `EpistemicEngine.`
;;;   prototypes collaborating over shared EMMU Scopes (NO fixed 2-engine topology,
;;;   NO model-name hardcoding, open-world extensible `role:` dispatch):
;;;     - `EpistemicEngine.`        — base prototype for any participant (`role:`, `engine-id:`, `profile:`).
;;;     - `ModelProposerEngine.`    — `role: 'proposer`; parameterized by ANY `ModelProfile.`
;;;       (`Qwen4MoeModelProfile.`, `Gemma4Moe26BModelProfile.`, `OpenJev4bDecisionProfile.`, ...).
;;;       Multiple heterogeneous proposers can co-exist in one mesh with per-candidate provenance.
;;;     - `IdwrEvaluatorEngine.`    — `role: 'evaluator`; Zero-Decode S_K-equivariant `EMMU ForkStar`
;;;       / `EMMU-HDS` scorer (1..N evaluators compose by calibrated probability aggregation).
;;;     - `MemTreeRetrieverEngine.` — `role: 'retriever`; tenant-isolated & DRed-safe O(log M)
;;;       `EMMU-MemTree` episodic context retrieval.
;;;     - `OracleVerifierEngine.`   — `role: 'verifier`; pluggable execution/formal/symbolic oracle
;;;       (compiler, CBMC, Lean, SysML, test sandbox, or model critic; 0..N compose fail-closed).
;;;     - Custom roles (`'critic`, `'repairer`, `'planner`, ...) plug directly into `EpistemicEngineMesh.`.

(import (only-in :clan/poo/object .o .@ .call .has?)
        :tao3k/kontinuum/profiles/inference/openjev-4b
        :tao3k/kontinuum/server/actor-protocol/idwr-inline-router)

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
(def EpistemicEngine.
  (.o
    engine-id: 'epistemic-engine
    role:      'custom
    profile:   #f
    profile-meta:
      (lambda (self)
        (let ((mp (.@ self profile)))
          (if mp
            `((engine-id    . ,(.@ self engine-id))
              (role         . ,(.@ self role))
              (profile-id   . ,(%slot-or mp 'profile-id 'unknown-profile))
              (family       . ,(%slot-or mp 'family (%slot-or mp 'arch 'generic)))
              (state-kind   . ,(%slot-or mp 'state-kind 'kv-paged))
              (weight-dtype . ,(%slot-or mp 'weight-dtype 'mxfp4)))
            `((engine-id    . ,(.@ self engine-id))
              (role         . ,(.@ self role))
              (profile-id   . symbolic-oracle)))))))

;; 2. Proposer Engine: any Inference ModelProfile plugs in via `profile:`.
(def ModelProposerEngine.
  (.o (:: @ EpistemicEngine.)
    engine-id:  'model-proposer
    role:       'proposer
    profile:    OpenJev4bDecisionProfile.
    propose-fn: (lambda (_self _scope _q-tokens _context)
                  (error "ModelProposerEngine.: override `propose-fn:` to supply candidate continuations"))
    propose:    (lambda (self scope q-tokens context)
                  ((.@ self propose-fn) self scope q-tokens context))))

;; 3. Epistemic Evaluator Engine: Zero-Decode S_K-equivariant ForkStar / HDS ranker.
(def IdwrEvaluatorEngine.
  (.o (:: @ EpistemicEngine.)
    engine-id:        'idwr-evaluator
    role:             'evaluator
    profile:          OpenJev4bDecisionProfile.
    transport-policy: DecisionRouterTransportPolicy.
    temperature:      1.0
    rank-candidates:
      (lambda (self scope req-domain q-tokens cand-flat cand-lens num-cands)
        (let-values (((ok? probs meta stats)
                      (idwr-emmu-scope-decide! scope req-domain q-tokens
                                               cand-flat cand-lens num-cands
                                               temperature: (.@ self temperature))))
          (unless ok?
            (error "IdwrEvaluatorEngine.rank-candidates failed" (.@ self engine-id) req-domain num-cands))
          (values probs meta stats)))))

;; 4. Episodic Memory Retriever Engine: Tenant-Isolated & DRed-Safe O(log M) EMMU-MemTree.
(def MemTreeRetrieverEngine.
  (.o (:: @ EpistemicEngine.)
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
    recall:      (lambda (self scope req-domain q-tokens spec)
                   ((.@ self recall-fn) self scope req-domain q-tokens spec))))

;; 5. Verifier Engine: pluggable execution / formal / symbolic oracle (0..N compose fail-closed).
(def OracleVerifierEngine.
  (.o (:: @ EpistemicEngine.)
    engine-id:        'oracle-verifier
    role:             'verifier
    profile:          #f
    oracle-fn:        (lambda (_self _child-scope _cand-idx _probs _prov)
                        (values #t #f))
    verify-candidate: (lambda (self child-scope cand-idx probs prov)
                        ((.@ self oracle-fn) self child-scope cand-idx probs prov))))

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

;; Merge candidate proposals from 1..N heterogeneous Proposer engines with provenance tracking.
(def (%merge-proposals proposers scope q-tokens context)
  (let loop ((ps proposers) (chunks '()) (lens-list '()) (provs '()) (tot-toks 0) (tot-k 0))
    (if (null? ps)
      (let ((flat (make-s32vector tot-toks 0))
            (lens (make-u32vector tot-k 0))
            (pvec (make-vector tot-k #f)))
        (let copy-chunks ((cs (reverse chunks)) (ls (reverse lens-list)) (pv (reverse provs))
                          (toff 0) (koff 0))
          (if (null? cs)
            (values flat lens tot-k pvec)
            (let* ((c (car cs)) (l (car ls)) (meta (car pv))
                   (cn (s32vector-length c)) (kn (u32vector-length l)))
              (do ((i 0 (fx+ i 1))) ((fx= i cn))
                (s32vector-set! flat (fx+ toff i) (s32vector-ref c i)))
              (do ((j 0 (fx+ j 1))) ((fx= j kn))
                (u32vector-set! lens (fx+ koff j) (u32vector-ref l j))
                (vector-set! pvec (fx+ koff j) meta))
              (copy-chunks (cdr cs) (cdr ls) (cdr pv) (fx+ toff cn) (fx+ koff kn))))))
      (let ((eng (car ps)))
        (let-values (((cf cl nk) (.call eng propose scope q-tokens context)))
          (loop (cdr ps)
                (cons cf chunks)
                (cons cl lens-list)
                (cons (.call eng profile-meta) provs)
                (fx+ tot-toks (s32vector-length cf))
                (fx+ tot-k nk)))))))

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

;; Run 0..N Verifier engines fail-closed; returns (values passed? notes-list).
(def (%run-verifiers verifiers child ci probs prov)
  (let loop ((vs verifiers) (notes '()))
    (if (null? vs)
      (values #t (reverse notes))
      (let ((v (car vs)))
        (let-values (((ok? note) (.call v verify-candidate child ci probs prov)))
          (let ((entry (cons (.@ v engine-id) note)))
            (if ok?
              (loop (cdr vs) (cons entry notes))
              (values #f (reverse (cons entry notes))))))))))

;; 6. Open-World N-Engine Epistemic Collaboration Mesh over EMMU Scopes.
(def EpistemicEngineMesh.
  (.o
    engines:             '()
    weaver-domain:       42
    child-emmu-slot:     1
    max-ssm-slots:       2
    max-backtracks:      3
    park-cartridge-path: "/tmp/kont_engine_mesh_parent.emmu"
    engines-by-role:
      (lambda (self target-role)
        (let loop ((es (.@ self engines)) (acc '()))
          (if (null? es)
            (reverse acc)
            (let ((e (car es)))
              (loop (cdr es) (if (eq? (.@ e role) target-role) (cons e acc) acc))))))
    with-engine:
      (lambda (self eng)
        (.o (:: @ self)
            engines: (append (.@ self engines) (list eng))))
    collaborate-step:
      (lambda (self parent-scope q-tokens child-ghost (memory-spec #f))
        (let* ((dom        (.@ self weaver-domain))
               (cslot      (.@ self child-emmu-slot))
               (cpath      (.@ self park-cartridge-path))
               (max-ssm    (.@ self max-ssm-slots))
               (max-bt     (.@ self max-backtracks))
               (retrievers (.call self engines-by-role 'retriever))
               (proposers  (.call self engines-by-role 'proposer))
               (evaluators (.call self engines-by-role 'evaluator))
               (verifiers  (.call self engines-by-role 'verifier))
               (critics    (.call self engines-by-role 'critic)))
          (unless (idwr-backtrack-budget-admitted? max-ssm max-ssm 0 max-bt 1)
            (error "REQ-IDWR-12 violated: max-ssm-slots must stay <= 2" max-ssm))
          (when (null? proposers)
            (error "EpistemicEngineMesh.: at least one 'proposer engine is required"))
          ;; Stage 1: Optional 0..N Retriever engines (tenant-isolated & DRed-safe EMMU-MemTree).
          (let* ((recalls (map (lambda (r) (.call r recall parent-scope dom q-tokens memory-spec))
                               retrievers))
                 (ctx `((recalls . ,recalls) (feedback . ()))))
            ;; Stage 2: 1..N Heterogeneous Proposer engines merge into unified candidate wave.
            (let-values (((cand-flat cand-lens num-cands prov-vec)
                          (%merge-proposals proposers parent-scope q-tokens ctx)))
              ;; Stage 3: 0..N Evaluator engines rank merged pool via Zero-Decode S_K ForkStar.
              (let* ((probs     (%evaluate-pool evaluators parent-scope dom q-tokens
                                                cand-flat cand-lens num-cands))
                     (ranked    (%sort-indices-desc probs num-cands))
                     (max-tries (min num-cands (fx+ 1 max-bt)))
                     (roster    (map (lambda (e) (.call e profile-meta)) (.@ self engines))))
                ;; Stage 4: O(1)-VRAM CoW Fork -> Write-Once Tier-3 Park -> Verifier Chain -> 64ms Backtrack.
                (let loop ((rem ranked) (attempt 0) (backtracks 0) (parked? #f) (sealed? #f) (feedback '()))
                  (if (or (null? rem) (fx>= attempt max-tries))
                    (begin
                      (when (file-exists? cpath) (delete-file cpath))
                      `((verified?       . #f)
                        (winning-idx     . -1)
                        (winning-source  . #f)
                        (winner-scope    . #f)
                        (attempts        . ,attempt)
                        (backtracks      . ,backtracks)
                        (peak-ssm-slots  . ,max-ssm)
                        (engine-roster   . ,roster)
                        (recalls         . ,recalls)
                        (feedback-log    . ,(reverse feedback))))
                    (let* ((ci   (car rem))
                           (prov (vector-ref prov-vec ci)))
                      (when parked?
                        (unless (idwr-emmu-scope-recall-cartridge! parent-scope dom cpath)
                          (when (file-exists? cpath) (delete-file cpath))
                          (error "Tier-3 Cartridge backtrack recall failed" cpath)))
                      (let* ((child (idwr-emmu-scope-fork parent-scope cslot))
                             (ctoks (%slice-cand-tokens cand-flat cand-lens ci))
                             (delta (%concat-s32 q-tokens ctoks))
                             (sig   (string->bytes (string-append "mesh-cand-" (number->string ci)))))
                        (unless (idwr-emmu-scope-publish! child sig delta child-ghost segment-role: 2)
                          (idwr-emmu-scope-close! child)
                          (when (file-exists? cpath) (delete-file cpath))
                          (error "Child CoW delta publish failed" ci))
                        (let* ((will-park? (and (fx< (fx+ attempt 1) max-tries) (not (null? (cdr rem)))))
                               (next-sealed? (or sealed? will-park?)))
                          (when will-park?
                            (if sealed?
                              (unless (idwr-emmu-scope-repark-symbolic! parent-scope)
                                (idwr-emmu-scope-close! child)
                                (when (file-exists? cpath) (delete-file cpath))
                                (error "Tier-3 Cartridge parent symbolic repark failed" cpath))
                              (unless (idwr-emmu-scope-park-cartridge! parent-scope cpath verify-and-escape?: #t)
                                (idwr-emmu-scope-close! child)
                                (when (file-exists? cpath) (delete-file cpath))
                                (error "Tier-3 Cartridge parent park failed" cpath))))
                          (let-values (((passed? vnotes) (%run-verifiers verifiers child ci probs prov)))
                            (if passed?
                              (begin
                                (when (file-exists? cpath) (delete-file cpath))
                                `((verified?       . #t)
                                  (winning-idx     . ,ci)
                                  (winning-source  . ,prov)
                                  (winner-scope    . ,child)
                                  (attempts        . ,(fx+ attempt 1))
                                  (backtracks      . ,backtracks)
                                  (peak-ssm-slots  . ,max-ssm)
                                  (engine-roster   . ,roster)
                                  (recalls         . ,recalls)
                                  (verifier-notes  . ,vnotes)
                                  (feedback-log    . ,(reverse feedback))))
                              (begin
                                (for-each (lambda (cr)
                                            (when (.has? cr 'critique)
                                              (.call cr critique child ci vnotes prov)))
                                          critics)
                                (idwr-emmu-scope-close! child)
                                (loop (cdr rem) (fx+ attempt 1) (fx+ backtracks 1) will-park? next-sealed?
                                      (cons (list ci prov vnotes) feedback)))))))))))))))))

(def (make-proposer-engine engine-id model-profile propose-fn)
  (.o (:: @ ModelProposerEngine.)
      engine-id:  engine-id
      profile:    model-profile
      propose-fn: propose-fn))

(def (make-evaluator-engine engine-id
                            decision-profile: (dp OpenJev4bDecisionProfile.)
                            temperature:      (temp : :real := 1.0))
  (.o (:: @ IdwrEvaluatorEngine.)
      engine-id:   engine-id
      profile:     dp
      temperature: temp))

(def (make-retriever-engine engine-id
                            decision-profile: (dp OpenJev4bDecisionProfile.)
                            temperature:      (temp : :real := 1.0))
  (.o (:: @ MemTreeRetrieverEngine.)
      engine-id:   engine-id
      profile:     dp
      temperature: temp))

(def (make-verifier-engine engine-id oracle-fn)
  (.o (:: @ OracleVerifierEngine.)
      engine-id: engine-id
      oracle-fn: oracle-fn))

(def (make-engine-mesh engines
                       weaver-domain:       (dom : :fixnum := 42)
                       child-emmu-slot:     (cslot : :fixnum := 1)
                       max-ssm-slots:       (mssm : :fixnum := 2)
                       max-backtracks:      (mbt : :fixnum := 3)
                       park-cartridge-path: (cpath : :string := "/tmp/kont_engine_mesh_parent.emmu"))
  (.o (:: @ EpistemicEngineMesh.)
      engines:             engines
      weaver-domain:       dom
      child-emmu-slot:     cslot
      max-ssm-slots:       mssm
      max-backtracks:      mbt
      park-cartridge-path: cpath))
