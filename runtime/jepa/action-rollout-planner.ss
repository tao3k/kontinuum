;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/jepa/action-rollout-planner
;;; Module:    Runtime.Jepa (Independent Joint-Embedding World & Duplex Framework)
;;;
;;; Multi-Horizon Action-Conditioned JEPA Latent Rollout, Variational Free-Energy
;;; `M-Cone` Dark-Row CEM Planner, Cumulative Lipschitz & `:gerbil-ascent` Causal
;;; Drift Truncation, Mid-Horizon Quotient Memoization, and `Plane-0` Holographic
;;; Multi-Wave `S2` Sparse-MoE Expert Pre-Staging.
;;;
;;; Bound 1-to-1 with:
;;;   `dev/proofs/lean/BeyondTransformerEdvm/MultiHorizonJepaRolloutAndServingLaw.lean`
;;; Strictly depends ONLY downward on `std/*` + `./types.ss` + `./quotient-manifold.ss`
;;; + `./duplex-provenance.ss` (ZERO sibling `runtime/*` or `server/*` imports!).

(import :std/sync/atomic
        (only-in :clan/poo/object .@ .call object?)
        :tao3k/kontinuum/std/contracts/joint-embedding-world
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 si-plasticity-cone?
                 si-plasticity-cone-active?
                 si-plasticity-cone-dim
                 si-plasticity-cone-mutated?
                 si-plasticity-cone-base-epoch
                 si-plasticity-apply-lora-wy-fvec
                 si-plasticity-bank-dim
                 si-plasticity-bank-rank
                 si-plasticity-bank-epoch
                 si-plasticity-bank-committed-u-box
                 si-plasticity-bank-committed-v-box)
        (only-in :tao3k/kontinuum/std/algorithms/sgpt-page-table
                 sgpt-page-table-rectification-epoch)
        (only-in :tao3k/kontinuum/std/algorithms/holographic-corouting-evolution
                 holo-corouting-index?
                 holo-index-plan-lookahead-prefetches!)
        "./types.ss"
        "./quotient-manifold.ss"
        "./duplex-provenance.ss")

(export
  jepa-world-base-transition-latent
  jepa-world-apply-plastic-residual
  jepa-world-predict-next-latent
  jepa-plan-multi-horizon-actions!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Dual-Mode Action-Conditioned Latent Transition Operator ──────────────

(def (%default-spine-action-step
       (z : :f32vector)
       (action-code : :fixnum)) => :f32vector
  (let* ((n     (f32vector-length z))
         (out   (make-f32vector n 0.0))
         (ac    (fxand action-code #x7f))
         (theta (fl* 0.015 (fixnum->flonum (fx+ 1 (fxand ac #x1f)))))
         (c     (flcos theta))
         (s     (flsin theta))
         (bias  (fl* 0.008 (fixnum->flonum (fx- (fxand ac #x0f) 8)))))
    (let lp ((i 0))
      (cond
        ((fx>= i n) out)
        ((fx< (fx+ i 1) n)
         (let* ((x0 (f32vector-ref z i))
                (x1 (f32vector-ref z (fx+ i 1)))
                (y0 (fl+ (fl- (fl* c x0) (fl* s x1)) bias))
                (y1 (fl- (fl+ (fl* s x0) (fl* c x1)) bias)))
           (f32vector-set! out i y0)
           (f32vector-set! out (fx+ i 1) y1)
           (lp (fx+ i 2))))
        (else
         (f32vector-set! out i (fl+ (f32vector-ref z i) bias))
         (lp (fx+ i 1)))))))

(def (%apply-uv-residual
       (d : :fixnum) (r : :fixnum)
       (u : :f32vector) (v : :f32vector)
       (y-base : :f32vector)) => :f32vector
  (let ((proj (make-f32vector r 0.0))
        (out  (make-f32vector d 0.0)))
    (let lp-k ((k 0))
      (when (fx< k r)
        (let lp-j ((j 0) (acc 0.0))
          (if (fx>= j d)
            (begin (f32vector-set! proj k acc) (lp-k (fx+ k 1)))
            (lp-j (fx+ j 1) (fl+ acc (fl* (f32vector-ref v (fx+ (fx* j r) k))
                                          (f32vector-ref y-base j))))))))
    (let lp-i ((i 0))
      (if (fx>= i d)
        out
        (let lp-k ((k 0) (acc (f32vector-ref y-base i)))
          (if (fx>= k r)
            (begin (f32vector-set! out i acc) (lp-i (fx+ i 1)))
            (lp-k (fx+ k 1) (fl+ acc (fl* (f32vector-ref u (fx+ (fx* i r) k))
                                          (f32vector-ref proj k))))))))))

(def (jepa-world-base-transition-latent
       (rt : jepa-world-runtime)
       (current-fvec : :f32vector)
       (action-code : :fixnum)) => :f32vector
  (let* ((proto (jepa-world-runtime-proto rt))
         (z0    (jepa-world-project-latent rt current-fvec))
         (raw   (if (eq? (.@ proto predictor-mode) 'trained-jepa-cartridge)
                  ((.@ (.@ proto attached-jepa-cartridge) predict-next-latent-fn) z0 action-code)
                  (%default-spine-action-step z0 action-code))))
    (jepa-world-project-latent rt raw)))

(def (jepa-world-apply-plastic-residual
       (rt : jepa-world-runtime)
       (y-base : :f32vector)
       plasticity-cone: (pcone #f)) => :f32vector
  (let ((pbank (jepa-world-runtime-plasticity-bank rt))
        (n     (f32vector-length y-base)))
    (cond
      ((and (si-plasticity-cone? pcone)
            (si-plasticity-cone-active? pcone)
            (fx= (si-plasticity-cone-dim pcone) n)
            (or (si-plasticity-cone-mutated? pcone)
                (fx> (si-plasticity-cone-base-epoch pcone) 1)))
       (si-plasticity-apply-lora-wy-fvec pcone y-base y-base))
      ((and (not pcone)
            (fx= (si-plasticity-bank-dim pbank) n)
            (fx> (si-plasticity-bank-epoch pbank) 1))
       (%apply-uv-residual
         n (si-plasticity-bank-rank pbank)
         (:- (atomic-box-ref (si-plasticity-bank-committed-u-box pbank) (memory-order acquire)) :f32vector)
         (:- (atomic-box-ref (si-plasticity-bank-committed-v-box pbank) (memory-order acquire)) :f32vector)
         y-base))
      (else y-base))))

(def (jepa-world-predict-next-latent
       (rt : jepa-world-runtime)
       (current-fvec : :f32vector)
       (action-code : :fixnum)
       plasticity-cone: (pcone #f)) => :f32vector
  (let* ((y-base (jepa-world-base-transition-latent rt current-fvec action-code))
         (y-res  (jepa-world-apply-plastic-residual rt y-base plasticity-cone: pcone)))
    (if (eq? y-res y-base)
      y-base
      (jepa-world-project-latent rt y-res))))

;; ── 2. Step Provenance Firewall & Mid-Horizon Quotient Step Cache ───────────

(def (%step-provenance-blocked?
       (rt : jepa-world-runtime)
       (st : jepa-action-step-spec)) => :boolean
  (using (s st :- jepa-action-step-spec)
    (let* ((proto  (jepa-world-runtime-proto rt))
           (peng   (jepa-world-runtime-provenance-engine rt))
           (rank   (if (object? s.action-proto)
                     (:- (.@ s.action-proto side-effect-rank) :fixnum)
                     0))
           (dred?  (and (jepa-ascent-provenance-engine? peng)
                        (fx> s.clause-id 0)
                        (jepa-ascent-clause-dred-retracted? peng s.clause-id)))
           (taint? (and (jepa-ascent-provenance-engine? peng)
                        (fx> s.clause-id 0)
                        (jepa-ascent-clause-unendorsed-tainted? peng s.clause-id)))
           (eff-pr (if taint? 'untrusted-screen-or-web-payload s.driver-provenance))
           (verd   (.call proto evaluate-actuation-firewall
                          eff-pr s.explicit-user-grant? rank s.step-risk-mnats)))
      (or dred?
          (not (eq? verd 'admit-zero-lmhead-dfa-actuation))))))

(def (%horizon-cap (proto : :t) (explicit-cap : :fixnum)) => :fixnum
  (let ((ccap (if (eq? (.@ proto predictor-mode) 'trained-jepa-cartridge)
                (:- (.@ (.@ proto attached-jepa-cartridge) rollout-horizon-cap) :fixnum)
                8)))
    (fxmax 1 (fxmin explicit-cap ccap))))

(def (%dedup-fixnums (xs : :list)) => :list
  (let lp ((rest xs) (seen '()) (acc '()))
    (cond
      ((null? rest) (reverse acc))
      ((memv (car rest) seen) (lp (cdr rest) seen acc))
      (else (lp (cdr rest) (cons (car rest) seen) (cons (car rest) acc))))))

;; ── 3. Multi-Horizon `M-Cone` CEM Action Planner & `Plane-0` Lookahead ──────

(def (jepa-plan-multi-horizon-actions!
       (rt : jepa-world-runtime)
       (initial-fvec : :f32vector)
       (goal-fvec : :f32vector)
       (candidates : :list)
       horizon-cap:            (horizon-cap : :fixnum := 6)
       dark-row-cap:           (dark-row-cap : :fixnum := 16)
       tokens-per-action:      (tokens-per-action : :fixnum := 12)
       backbone-body-bytes:    (backbone-bytes : :fixnum := 32768)
       full-lmhead-bytes:      (lmhead-bytes : :fixnum := 16384)
       latent-predictor-bytes: (pred-bytes : :fixnum := 4096)
       risk-weight-milli:      (risk-weight-milli : :fixnum := 200)
       info-weight-milli:      (info-weight-milli : :fixnum := 50))
  => jepa-multi-horizon-plan-receipt
  (let* ((proto      (jepa-world-runtime-proto rt))
         (p-ep       (si-plasticity-bank-epoch (jepa-world-runtime-plasticity-bank rt)))
         (d-ep       (sgpt-page-table-rectification-epoch (jepa-world-runtime-page-table rt)))
         (tau        (:- (.@ proto tau-cert-mnats-ceiling) :fixnum))
         (step-lip   (fxmax 1 (:- (.@ proto lipschitz-error-bound-milli) :fixnum)))
         (hcap       (%horizon-cap proto horizon-cap))
         (z-init     (jepa-world-project-latent rt initial-fvec))
         (z-goal     (jepa-world-project-latent rt goal-fvec))
         (step-memo  '()) ;; list of (depth action-code mask z-in z-out)
         (exec-steps 0)
         (coal-steps 0)
         (max-req-h  0)
         (max-cert-h 0)
         (clause-ht  (make-hash-table-eq))
         (scores-rev '()))
    (for-each
      (lambda (cand)
        (using (cp cand :- jepa-candidate-action-plan)
          (let* ((raw-steps cp.action-steps)
                 (req-h     (fxmin hcap (length raw-steps))))
            (when (fx> req-h max-req-h) (set! max-req-h req-h))
            (let lp ((rest raw-steps)
                     (depth 0)
                     (z-cur (jepa-world-project-latent rt z-init plasticity-cone: cp.plasticity-cone))
                     (cum-err 0)
                     (cum-risk 0)
                     (tot-fe 0)
                     (last-dist (jepa-world-energy-distance-milli rt z-init z-goal))
                     (cids-rev '())
                     (p-blocked? #f)
                     (truncated? #f))
              (if (or (fx>= depth req-h) (null? rest))
                ;; Terminal goal energy `2 * E(z_H, z*)` + horizon-normalized path free energy `(1/H) * sum sfe_h`:
                ;; prevents 1-step greedy local-minimum stalling from beating true multi-step goal arrival!
                (let* ((adm?    (and (not p-blocked?) (fx> depth 0)))
                       (term-fe (fx+ (fx* 2 last-dist)
                                     (fxquotient tot-fe (fxmax 1 depth)))))
                  (when (fx> depth max-cert-h) (set! max-cert-h depth))
                  (hash-put! clause-ht cp.plan-id (%dedup-fixnums (reverse cids-rev)))
                  (set! scores-rev
                    (cons (make-jepa-plan-trajectory-score
                            cp.plan-id adm? p-blocked? truncated?
                            req-h depth last-dist term-fe cum-err cum-risk z-cur)
                          scores-rev)))
                (let ((st (:- (car rest) jepa-action-step-spec)))
                  (using (s st :- jepa-action-step-spec)
                    (cond
                      ((%step-provenance-blocked? rt st)
                       (jepa-record-telemetry! 13 1)
                       (hash-put! clause-ht cp.plan-id (%dedup-fixnums (reverse cids-rev)))
                       (set! scores-rev
                         (cons (make-jepa-plan-trajectory-score
                                 cp.plan-id #f #t truncated?
                                 req-h depth last-dist
                                 (fx+ (fx* 2 last-dist) (fxquotient tot-fe (fxmax 1 depth)))
                                 cum-err cum-risk z-cur)
                               scores-rev)))
                      (else
                       (let ((next-err  (fx+ cum-err step-lip))
                             (next-risk (fx+ cum-risk (fxmax 0 s.step-risk-mnats))))
                         (if (not (multi-horizon-jepa-step-admissible?
                                    next-err s.logit-margin-milli next-risk tau s.ascent-consistent?))
                           ;; Fail-closed truncation at maximal certified prefix `depth`!
                           (begin
                             (jepa-record-telemetry! 15 1)
                             (when (fx> depth max-cert-h) (set! max-cert-h depth))
                             (hash-put! clause-ht cp.plan-id (%dedup-fixnums (reverse cids-rev)))
                             (set! scores-rev
                               (cons (make-jepa-plan-trajectory-score
                                       cp.plan-id (fx> depth 0) #f #t
                                       req-h depth last-dist
                                       (fx+ (fx* 2 last-dist) (fxquotient tot-fe (fxmax 1 depth)))
                                       cum-err cum-risk z-cur)
                                     scores-rev)))
                           ;; Step certified: reuse mid-horizon quotient memo or predict next latent
                           (let* ((cached-z
                                    (let mlp ((ms step-memo))
                                      (if (null? ms)
                                        #f
                                        (let* ((m     (car ms))
                                               (md    (:- (car m) :fixnum))
                                               (mac   (:- (cadr m) :fixnum))
                                               (mmask (caddr m))
                                               (mzin  (:- (cadddr m) :f32vector))
                                               (mzout (:- (car (cddddr m)) :f32vector)))
                                          (if (and (fx= md depth)
                                                   (fx= mac s.action-code)
                                                   (.call proto coalesce-continuations?
                                                          (jepa-world-energy-distance-milli rt z-cur mzin)
                                                          cp.causal-support-mask mmask
                                                          p-ep p-ep d-ep d-ep))
                                            mzout
                                            (mlp (cdr ms)))))))
                                  (z-next
                                    (if cached-z
                                      (begin
                                        (set! coal-steps (fx+ coal-steps 1))
                                        (jepa-record-telemetry! 0 1)
                                        cached-z)
                                      (let ((zn (jepa-world-predict-next-latent
                                                  rt z-cur s.action-code
                                                  plasticity-cone: cp.plasticity-cone)))
                                        (set! exec-steps (fx+ exec-steps 1))
                                        (jepa-record-telemetry! 14 1)
                                        (set! step-memo
                                          (cons (list depth s.action-code cp.causal-support-mask z-cur zn)
                                                step-memo))
                                        zn)))
                                  (gdist (jepa-world-energy-distance-milli rt z-next z-goal))
                                  ;; Directed epistemic progress (goal-energy contraction), immune to Noisy-TV jitter!
                                  (igain (fxmax 0 (fx- last-dist gdist)))
                                  (sfe   (jepa-variational-step-free-energy-milli
                                           gdist s.step-risk-mnats igain
                                           risk-weight-milli info-weight-milli))
                                  (ncids (append (reverse s.predicted-clause-ids) cids-rev)))
                             (lp (cdr rest) (fx+ depth 1) z-next next-err next-risk
                                 (fx+ tot-fe sfe) gdist ncids #f #f)))))))))))))
      candidates)
    (let* ((scores (reverse scores-rev))
           (winner
             (let wlp ((xs scores) (best #f))
               (if (null? xs)
                 best
                 (let ((cur (:- (car xs) jepa-plan-trajectory-score)))
                   (if (not (jepa-plan-trajectory-score-admissible? cur))
                     (wlp (cdr xs) best)
                     (if (not best)
                       (wlp (cdr xs) cur)
                       (let ((b (:- best jepa-plan-trajectory-score)))
                         (if (or (fx< (jepa-plan-trajectory-score-total-free-energy-milli cur)
                                      (jepa-plan-trajectory-score-total-free-energy-milli b))
                                 (and (fx= (jepa-plan-trajectory-score-total-free-energy-milli cur)
                                           (jepa-plan-trajectory-score-total-free-energy-milli b))
                                      (fx< (jepa-plan-trajectory-score-final-goal-dist-milli cur)
                                           (jepa-plan-trajectory-score-final-goal-dist-milli b))))
                           (wlp (cdr xs) cur)
                           (wlp (cdr xs) best)))))))))
           (win-id   (and winner (jepa-plan-trajectory-score-plan-id (:- winner jepa-plan-trajectory-score))))
           (win-h    (if winner (jepa-plan-trajectory-score-certified-horizon (:- winner jepa-plan-trajectory-score)) 0))
           (win-cids (if win-id (or (hash-get clause-ht win-id) '()) '()))
           (holo     (jepa-world-runtime-holo-index rt))
           (co-plan  (if (and (holo-corouting-index? holo) (pair? win-cids))
                       (holo-index-plan-lookahead-prefetches!
                         holo win-cids 4000 800 400)
                       #f))
           (k-cnt    (length candidates))
           (waves-k  (fxmax 1 (fxquotient (fx+ (fxmax 1 k-cnt) (fx- (fxmax 1 dark-row-cap) 1))
                                          (fxmax 1 dark-row-cap))))
           (cem-b    (fx* waves-k (multi-horizon-jepa-rollout-dram-bytes
                                    (fxmax 1 max-cert-h) pred-bytes)))
           (tree-b   (token-tree-mcts-rollout-dram-bytes
                       (fxmax 1 k-cnt) (fxmax 1 max-req-h) tokens-per-action
                       backbone-bytes lmhead-bytes))
           (pgain    (exact->inexact (.call proto shannon-compression-gain
                                            (fxmax 1 tree-b) (fxmax 1 cem-b)))))
      (make-jepa-multi-horizon-plan-receipt
        win-id winner scores k-cnt max-req-h win-h
        coal-steps exec-steps 0 cem-b tree-b pgain co-plan))))
