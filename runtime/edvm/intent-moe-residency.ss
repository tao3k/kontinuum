;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/intent-moe-residency
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Intent- & Reasoning-Driven Demand-Paged MoE Hot-Reload, Causal Zero-Zombie Unload,
;;; and Shannon Rate-Distortion Adaptive-K Router (< 400 LOC, composing `./intent-moe-bank-core.ss`).

(import "./intent-moe-bank-core.ss")

(export
  (import: "./intent-moe-bank-core.ss")
  intent-moe-bind-user-intent!
  intent-moe-enter-reasoning-phase!
  intent-moe-unload-reasoning-clause!
  intent-moe-observe-coactivation!
  intent-moe-predict-next-experts
  intent-moe-route-adaptive!
  intent-moe-bank-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def (%hints-for-layer hints (layer : :fixnum)) => :list
  (cond
    ((vector? hints)
     (if (and (fx>= layer 0) (fx< layer (vector-length hints)))
       (let ((x (vector-ref hints layer))) (if (list? x) x '())) '()))
    ((list? hints) hints)
    (else '())))

;; ── Real User Intent Binding: Proactive Hot-Reload + Superseded Unload ───────

(def (intent-moe-bind-user-intent! (bank : intent-moe-bank) (intent-id : :fixnum)
                                   (speech-act : :symbol) expert-hints
                                   unload-superseded?: (unload-old? #t)) => :fixnum
  (using (b bank :- intent-moe-bank)
    (let ((prev-intent b.active-intent-id) (reloaded 0))
      (set! b.active-intent-id intent-id)
      (set! b.active-speech-act speech-act)
      (let llp ((l 0))
        (when (fx< l b.n-layers)
          (let ((hints (%hints-for-layer expert-hints l))
                (svec  (vector-ref b.layers l)))
            (vector-set! b.predicted-by-layer l hints)
            (when (and unload-old? (fx> prev-intent 0) (not (fx= prev-intent intent-id)))
              (let elp ((e b.base-core-cap))
                (when (fx< e b.n-experts)
                  (let ((s (vector-ref svec e)))
                    (when (and (not (eq? (intent-moe-slot-tier s) 'base-core))
                               (not (eq? (intent-moe-slot-tier s) 'cold-unloaded))
                               (fx= (intent-moe-slot-owner-intent s) prev-intent)
                               (not (memv e hints)))
                      (if (intent-moe-can-evict-or-unload? b.base-core-cap s)
                        (intent-moe-unload-slot! bank s)
                        (begin
                          (set! (intent-moe-slot-deferred-unload? s) #t)
                          (set! b.deferred-unloads (fx+ b.deferred-unloads 1))
                          (irm-record-telemetry! 6 1)))))
                  (elp (fx+ e 1)))))
            (for-each
              (lambda (eid)
                (let ((s (intent-moe-slot-ref bank l eid)))
                  (when (and s (eq? (intent-moe-slot-tier s) 'cold-unloaded))
                    (when (intent-moe-hot-reload-expert!
                            bank l eid intent-id: intent-id clause-id: 0
                            source: 'intent protect-eids: hints)
                      (set! reloaded (fx+ reloaded 1))))))
              hints))
          (llp (fx+ l 1))))
      reloaded)))

;; ── Reasoning Phase Hot-Reload & Causal Zero-Zombie Unload ───────────────────

(def (intent-moe-enter-reasoning-phase! (bank : intent-moe-bank) (clause-id : :fixnum)
                                        (phase-sym : :symbol) predicted-experts) => :fixnum
  (using (b bank :- intent-moe-bank)
    (let ((reloaded 0))
      (set! b.active-clause-id clause-id)
      (set! b.active-reasoning-phase phase-sym)
      (let llp ((l 0))
        (when (fx< l b.n-layers)
          (let* ((preds  (%hints-for-layer predicted-experts l))
                 (cur    (vector-ref b.predicted-by-layer l))
                 (merged (let lp ((xs preds) (acc cur))
                           (if (null? xs) acc
                             (lp (cdr xs) (if (memv (car xs) acc) acc (cons (car xs) acc)))))))
            (vector-set! b.predicted-by-layer l merged)
            (for-each
              (lambda (eid)
                (let ((s (intent-moe-slot-ref bank l eid)))
                  (when (and s (eq? (intent-moe-slot-tier s) 'cold-unloaded))
                    (when (intent-moe-hot-reload-expert!
                            bank l eid intent-id: b.active-intent-id clause-id: clause-id
                            source: 'reasoning protect-eids: preds)
                      (set! reloaded (fx+ reloaded 1))))))
              preds))
          (llp (fx+ l 1))))
      reloaded)))

(def (intent-moe-unload-reasoning-clause! (bank : intent-moe-bank) (dead-clause-id : :fixnum)) => :fixnum
  (using (b bank :- intent-moe-bank)
    (if (fx<= dead-clause-id 0) 0
      (let ((unloaded 0))
        (let llp ((l 0))
          (when (fx< l b.n-layers)
            (let ((svec (vector-ref b.layers l)))
              (let elp ((e b.base-core-cap))
                (when (fx< e b.n-experts)
                  (let ((s (vector-ref svec e)))
                    (when (and (not (eq? (intent-moe-slot-tier s) 'base-core))
                               (not (eq? (intent-moe-slot-tier s) 'cold-unloaded))
                               (fx= (intent-moe-slot-owner-clause s) dead-clause-id))
                      (if (intent-moe-can-evict-or-unload? b.base-core-cap s)
                        (begin (intent-moe-unload-slot! bank s) (set! unloaded (fx+ unloaded 1)))
                        (begin
                          (set! (intent-moe-slot-deferred-unload? s) #t)
                          (set! b.deferred-unloads (fx+ b.deferred-unloads 1))
                          (irm-record-telemetry! 6 1)))))
                  (elp (fx+ e 1)))))
            (llp (fx+ l 1))))
        (when (fx= b.active-clause-id dead-clause-id)
          (set! b.active-clause-id 0)
          (set! b.active-reasoning-phase 'folded-or-retracted))
        unloaded))))

;; ── Bounded Online Cyclic Cross-Layer Co-Activation Predictor (l -> (l+1) mod L)

(def (intent-moe-observe-coactivation! (bank : intent-moe-bank) (prev-layer : :fixnum)
                                       (prev-eids : :list) (next-eids : :list)) => :void
  (using (b bank :- intent-moe-bank)
    (when (and (fx>= b.n-layers 2) (fx>= prev-layer 0) (fx< prev-layer b.n-layers)
               (pair? prev-eids) (pair? next-eids))
      (let ((ceids b.coact-eids) (ccnts b.coact-counts) (nexp b.n-experts)
            (lbase (fx* prev-layer (fx* b.n-experts 4))))
        (for-each
          (lambda (pe)
            (when (and (fixnum? pe) (fx>= pe 0) (fx< pe nexp))
              (let ((base (fx+ lbase (fx* pe 4))))
                (for-each
                  (lambda (ne)
                    (when (and (fixnum? ne) (fx>= ne 0) (fx< ne nexp))
                      (let lp ((k 0) (hit -1) (emp -1) (mi 0) (mc (s32vector-ref ccnts base)))
                        (if (fx>= k 4)
                          (begin
                            (cond
                              ((fx>= hit 0)
                               (s32vector-set! ccnts (fx+ base hit) (fx+ (s32vector-ref ccnts (fx+ base hit)) 1)))
                              ((fx>= emp 0)
                               (s32vector-set! ceids (fx+ base emp) ne)
                               (s32vector-set! ccnts (fx+ base emp) 1))
                              ((fx<= mc 1)
                               (s32vector-set! ceids (fx+ base mi) ne)
                               (s32vector-set! ccnts (fx+ base mi) 1))
                              (else
                               (s32vector-set! ccnts (fx+ base mi) (fx- mc 1))))
                            (set! b.coact-observations (fx+ b.coact-observations 1)))
                          (let* ((idx (fx+ base k))
                                 (ce  (s32vector-ref ceids idx))
                                 (cc  (s32vector-ref ccnts idx)))
                            (if (fx= ce ne)
                              (lp 4 k emp mi mc)
                              (lp (fx+ k 1) hit (if (and (fx< emp 0) (fx< ce 0)) k emp)
                                  (if (fx< cc mc) k mi) (if (fx< cc mc) cc mc))))))))
                  next-eids))))
          prev-eids))))
  (void))

(def (intent-moe-predict-next-experts (bank : intent-moe-bank) (cur-layer : :fixnum)
                                      (cur-eids : :list) max-preds: (max-preds 2)
                                      min-score: (min-score 2)) => :list
  (using (b bank :- intent-moe-bank)
    (if (or (fx< b.n-layers 2) (fx< cur-layer 0) (fx>= cur-layer b.n-layers)
            (fx<= max-preds 0) (null? cur-eids))
      '()
      (let ((ceids b.coact-eids) (ccnts b.coact-counts) (nexp b.n-experts)
            (lbase (fx* cur-layer (fx* b.n-experts 4)))
            (scores b.coact-scores))
        (let zlp ((e 0))
          (when (##fx< e nexp)
            (##s32vector-set! scores e 0)
            (zlp (##fx+ e 1))))
        (for-each
          (lambda (pe)
            (when (and (fixnum? pe) (fx>= pe 0) (fx< pe nexp))
              (let ((base (fx+ lbase (fx* pe 4))))
                (let lp ((k 0))
                  (when (fx< k 4)
                    (let* ((idx (fx+ base k))
                           (ne  (s32vector-ref ceids idx))
                           (cc  (s32vector-ref ccnts idx)))
                      (when (and (fx>= ne 0) (fx< ne nexp) (fx> cc 0))
                        (s32vector-set! scores ne (fx+ (s32vector-ref scores ne) cc))))
                    (lp (fx+ k 1)))))))
          cur-eids)
        (let pick ((p 0) (acc '()))
          (if (fx>= p max-preds)
            (let ((out (reverse acc)))
              (when (pair? out)
                (set! b.coact-predictions (fx+ b.coact-predictions (length out))))
              out)
            (let best ((e 0) (be -1) (bs (fxmax 0 (fx- min-score 1))))
              (if (fx>= e nexp)
                (if (fx>= be 0)
                  (begin (s32vector-set! scores be 0) (pick (fx+ p 1) (cons be acc)))
                  (pick max-preds acc))
                (let ((sc (s32vector-ref scores e)))
                  (if (fx> sc bs) (best (fx+ e 1) e sc) (best (fx+ e 1) be bs)))))))))))

;; ── Shannon Adaptive-K + Three-Way Hot/Cold Arbitration ──────────────────────

(def (intent-moe-route-adaptive! (bank : intent-moe-bank) (layer : :fixnum)
                                 (rscores : :f32vector) (nexp : :fixnum) (k-max : :fixnum)
                                 (grammar-constrained? : :boolean := #f))
  (using (b bank :- intent-moe-bank)
    (let* ((kcap    (fxmin nexp (fxmax 1 k-max)))
           (cands   (let lp ((k 0) (picked '()))
                      (if (fx>= k kcap) (reverse picked)
                        (let find-best ((e 0) (bi -1) (bv -inf.0))
                          (if (fx>= e nexp) (lp (fx+ k 1) (cons bi picked))
                            (let ((sc (f32vector-ref rscores e)))
                              (if (and (not (memv e picked)) (or (fx< bi 0) (fl> sc bv)))
                                (find-best (fx+ e 1) e sc)
                                (find-best (fx+ e 1) bi bv))))))))
           (csum    (let lp ((es cands) (s 0.0))
                      (if (null? es) (if (fl> s 0.0) s 1.0)
                        (lp (cdr es) (fl+ s (flmax 0.0 (f32vector-ref rscores (car es))))))))
           (strict? (or b.exact-lossless? grammar-constrained?))
           (preds   (if (and (fx>= layer 0) (fx< layer b.n-layers))
                      (vector-ref b.predicted-by-layer layer) '())))
      (set! b.total-tokens (fx+ b.total-tokens 1))
      (set! b.fixed-topk-experts (fx+ b.fixed-topk-experts kcap))
      (set! b.epoch (fx+ b.epoch 1))
      (let lp ((rem cands) (chosen '()) (pinned '()) (has-hot? #f)
               (covered-bps 0) (rem-budget (if strict? 0 b.tau-tail-bps)))
        (if (null? rem)
          (let* ((final-chosen (if (null? chosen) (list (car cands)) (reverse chosen)))
                 (k-eff        (length final-chosen))
                 (k-saved      (fxmax 0 (fx- kcap k-eff))))
            (set! b.adaptive-experts (fx+ b.adaptive-experts k-eff))
            (when (fx> k-saved 0)
              (set! b.saved-expert-bytes (+ b.saved-expert-bytes (* k-saved b.expert-bytes)))
              (irm-record-telemetry! 8 k-saved))
            (values final-chosen pinned))
          (let* ((e        (car rem))
                 (sc       (flmax 0.0 (f32vector-ref rscores e)))
                 (mass-bps (fxmin 10000 (fxmax 0 (inexact->exact (flround (fl* 10000.0 (fl/ sc csum)))))))
                 (slot     (intent-moe-slot-ref bank layer e))
                 (stier    (if slot (intent-moe-slot-tier slot) 'cold-unloaded))
                 (lossy?   (or (eq? stier 'q2-eora) (eq? stier 'q2-warm)))
                 (hot?     (and slot (intent-moe-resident-tier? stier) (not (and strict? lossy?)))))
            (cond
              ((and (not strict?) has-hot? (not (null? chosen))
                    (fx>= covered-bps (fx- 10000 b.tau-tail-bps)) (fx<= mass-bps rem-budget))
               (set! b.tail-pruned (fx+ b.tail-pruned 1)) (irm-record-telemetry! 1 1)
               (lp (cdr rem) chosen pinned has-hot? covered-bps (fx- rem-budget mass-bps)))
              (hot?
               (set! (intent-moe-slot-last-epoch slot) b.epoch)
               (set! (intent-moe-slot-miss-streak slot) 0)
               (intent-moe-pin-expert! bank layer e)
               (set! b.hot-hits (fx+ b.hot-hits 1)) (irm-record-telemetry! 0 1)
               (lp (cdr rem) (cons e chosen) (cons e pinned) #t (fx+ covered-bps mass-bps) rem-budget))
              ((intent-moe-admit-tail-prune? b.exact-lossless? grammar-constrained? has-hot? mass-bps rem-budget)
               (set! b.tail-pruned (fx+ b.tail-pruned 1)) (irm-record-telemetry! 1 1)
               (lp (cdr rem) chosen pinned has-hot? covered-bps (fx- rem-budget mass-bps)))
              (else
               (let* ((streak (if slot
                                (let ((nx (fx+ (intent-moe-slot-miss-streak slot) 1)))
                                  (set! (intent-moe-slot-miss-streak slot) nx) nx)
                                1))
                      (pred?  (and (memv e preds) #t)))
                 (if (and (fx> b.lookahead-horizon 0)
                          (intent-moe-admit-demand-hot-reload? streak b.promote-threshold pred?)
                          (intent-moe-hot-reload-expert!
                            bank layer e intent-id: b.active-intent-id clause-id: b.active-clause-id
                            source: 'demand protect-eids: chosen))
                   (begin
                     (intent-moe-pin-expert! bank layer e)
                     (lp (cdr rem) (cons e chosen) (cons e pinned) #t (fx+ covered-bps mass-bps) rem-budget))
                   (begin
                     (when (procedure? b.coexist-stream-fn) (b.coexist-stream-fn b.expert-bytes))
                     (set! b.host-simd-fallbacks (fx+ b.host-simd-fallbacks 1)) (irm-record-telemetry! 7 1)
                     (lp (cdr rem) (cons e chosen) pinned has-hot? (fx+ covered-bps mass-bps) rem-budget))))))))))))

(def (intent-moe-bank-stats (bank : intent-moe-bank)) => :list
  (using (b bank :- intent-moe-bank)
    (list (cons 'n-layers b.n-layers) (cons 'n-experts b.n-experts)
          (cons 'base-core-cap b.base-core-cap) (cons 'cap-per-layer b.cap-per-layer)
          (cons 'active-intent-id b.active-intent-id) (cons 'active-speech-act b.active-speech-act)
          (cons 'active-clause-id b.active-clause-id) (cons 'active-reasoning-phase b.active-reasoning-phase)
          (cons 'total-tokens b.total-tokens) (cons 'fixed-topk-experts b.fixed-topk-experts)
          (cons 'adaptive-experts b.adaptive-experts) (cons 'hot-hits b.hot-hits)
          (cons 'tail-pruned b.tail-pruned) (cons 'intent-hot-reloads b.intent-hot-reloads)
          (cons 'reasoning-hot-reloads b.reasoning-hot-reloads) (cons 'demand-hot-reloads b.demand-hot-reloads)
          (cons 'causal-unloads b.causal-unloads) (cons 'deferred-unloads b.deferred-unloads)
          (cons 'host-simd-fallbacks b.host-simd-fallbacks) (cons 'reloaded-bytes b.reloaded-bytes)
          (cons 'unloaded-bytes b.unloaded-bytes) (cons 'saved-expert-bytes b.saved-expert-bytes)
          (cons 'coact-observations b.coact-observations) (cons 'coact-predictions b.coact-predictions))))
