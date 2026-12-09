;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Temporal Causality x Live `:gerbil-ascent` Semi-Naive Datalog
;;; Expert Trigger Engine (`reasoning/temporal-causality/expert-trigger.ss`).
;;;
;;; Pure domain module (ZERO `server/`, ZERO HTTP, ZERO C11 dependency):
;;;   - Models bi-temporal causal transitions (`causal_edge`), valid-time active
;;;     seeds (`active_seed`), bi-temporal retractions (`retracted_seed` ->
;;;     transitive `retracted_cone`), immutable `floor_expert`, active/parked
;;;     `pinned_expert`, and cross-wave valid-time `hot_stable` experts.
;;;   - Uses stratified negation (`not`) to guarantee Lean 4 Theorem 16:
;;;     `safe_evict` is strictly disjoint from `must_pin ∪ causal_active`.

(import :gerbil-ascent/program/api
        (only-in :tao3k/kontinuum/runtime/decode/causal-spec register-causal-expert-analyzer!))

(export (struct-out causal-expert-trigger-report)
        ascent-analyze-causal-experts)

(defstruct causal-expert-trigger-report
  ((causal-active    : :list)
   (retracted-cone   : :list)
   (must-pin         : :list)
   (trigger-prefetch : :list)
   (promote-tier1    : :list)
   (safe-evict       : :list)
   (edb-row-count    : :fixnum))
  final: #t
  id: tao3k/kontinuum#causal-expert-trigger-report)

(def (%make-causal-expert-trigger-program)
  (relational-program
   ;; Base EDB relations (bi-temporal causal graph + C4 strata + continuation pins)
   (relation expert_node (id) '())
   (relation floor_expert (id) '())
   (relation pinned_expert (id) '())
   (relation causal_edge (src dst) '())
   (relation active_seed (id) '())
   (relation retracted_seed (id) '())
   (relation hot_stable (id) '())

   ;; Derived IDB relations (stratified negation `not` guarantees safety)
   (relation retracted_cone (id))
   (relation causal_active (id))
   (relation must_pin (id))
   (relation trigger_prefetch (id))
   (relation promote_tier1 (id))
   (relation safe_evict (id))

   ;; 1. Bi-temporal retraction cone (handles arbitrary cyclic causal graphs)
   (rule (retracted_cone ?x)
     (retracted_seed ?x))
   (rule (retracted_cone ?dst)
     (retracted_cone ?src)
     (causal_edge ?src ?dst))

   ;; 2. Causally live experts reachable from active valid-time seeds outside retracted cone
   (rule (causal_active ?x)
     (active_seed ?x)
     (not (retracted_cone ?x)))
   (rule (causal_active ?dst)
     (causal_active ?src)
     (causal_edge ?src ?dst)
     (not (retracted_cone ?dst)))

   ;; 3. Un-evictable floor + active/parked continuation pin union
   (rule (must_pin ?x)
     (floor_expert ?x))
   (rule (must_pin ?x)
     (pinned_expert ?x))

   ;; 4. Proactive Lane-B prefetch targets (causally reachable non-floor experts)
   (rule (trigger_prefetch ?x)
     (causal_active ?x)
     (expert_node ?x)
     (not (floor_expert ?x)))

   ;; 5. Tier-1 contiguous hot-slab promotion (valid-time stable AND causally active)
   (rule (promote_tier1 ?x)
     (hot_stable ?x)
     (causal_active ?x)
     (expert_node ?x))

   ;; 6. Safe early-evict set (strictly disjoint from must_pin and causal_active; Lean Thm 16)
   (rule (safe_evict ?x)
     (expert_node ?x)
     (not (must_pin ?x))
     (not (causal_active ?x)))

   (limits 2048 16384 65536)))

(def %causal-ascent-mu (make-mutex 'kont-causal-expert-ascent))
(def %causal-ascent-prog #f)

(def (%get-causal-expert-program)
  (or %causal-ascent-prog
      (begin
        (mutex-lock! %causal-ascent-mu)
        (let ((res (with-catch
                     (lambda (e) (mutex-unlock! %causal-ascent-mu) (raise e))
                     (lambda ()
                       (unless %causal-ascent-prog
                         (set! %causal-ascent-prog (%make-causal-expert-trigger-program)))
                       %causal-ascent-prog))))
          (mutex-unlock! %causal-ascent-mu)
          res))))

(def (%dedup-symbols (xs : :list)) => :list
  (let ((seen (make-hash-table-eq)))
    (let lp ((rest xs) (acc '()))
      (if (null? rest)
        (reverse acc)
        (let ((x (car rest)))
          (if (or (not x) (hash-key? seen x))
            (lp (cdr rest) acc)
            (begin
              (hash-put! seen x #t)
              (lp (cdr rest) (cons x acc)))))))))

(def (ascent-analyze-causal-experts (expert-ids : :list)
                                    (floor-ids : :list)
                                    (pinned-ids : :list := '())
                                    (causal-edges : :list := '())
                                    (active-seeds : :list := '())
                                    (retracted-seeds : :list := '())
                                    (stable-hot-ids : :list := '()))
  => causal-expert-trigger-report
  (let* ((sym->num (make-hash-table-eq))
         (num->sym (make-hash-table))
         (next-id  1)
         (intern!
          (lambda (s)
            (or (hash-get sym->num s)
                (let ((n next-id))
                  (set! next-id (fx+ n 1))
                  (hash-put! sym->num s n)
                  (hash-put! num->sym n s)
                  n))))
         (node-rows (map (lambda (s) (list (intern! s))) expert-ids))
         (flr-rows  (map (lambda (s) (list (intern! s))) floor-ids))
         (pin-rows  (map (lambda (s) (list (intern! s))) pinned-ids))
         (edg-rows  (map (lambda (e) (list (intern! (car e)) (intern! (cdr e)))) causal-edges))
         (act-rows  (map (lambda (s) (list (intern! s))) active-seeds))
         (ret-rows  (map (lambda (s) (list (intern! s))) retracted-seeds))
         (hot-rows  (map (lambda (s) (list (intern! s))) stable-hot-ids))
         (edb-cnt   (fx+ (length node-rows) (length flr-rows) (length pin-rows)
                         (length edg-rows) (length act-rows) (length ret-rows) (length hot-rows)))
         (prog      (%get-causal-expert-program))
         (sess      (relational-open-program-session prog)))
    (relational-program-transaction!
      sess
      `((expert_node    . ,node-rows)
        (floor_expert   . ,flr-rows)
        (pinned_expert  . ,pin-rows)
        (causal_edge    . ,edg-rows)
        (active_seed    . ,act-rows)
        (retracted_seed . ,ret-rows)
        (hot_stable     . ,hot-rows)))
    (let* ((res (relational-program-session-run sess))
           (q-syms
            (lambda (rel)
              (%dedup-symbols
                (map (lambda (row) (hash-get num->sym (:- (car row) :fixnum)))
                     (relational-program-query res rel))))))
      (make-causal-expert-trigger-report
        (q-syms 'causal_active)
        (q-syms 'retracted_cone)
        (q-syms 'must_pin)
        (q-syms 'trigger_prefetch)
        (q-syms 'promote_tier1)
        (q-syms 'safe_evict)
        edb-cnt))))

;; Register `:gerbil-ascent` analyzer hook with `runtime/decode/causal-spec.ss`
;; (strictly acyclic `Reasoning.temporal-causality -> Runtime.decode` direction).
(register-causal-expert-analyzer!
  (lambda (all-experts floor-experts pinned-experts causal-edges active-seeds retracted-seeds hot-stable)
    (let ((rep (ascent-analyze-causal-experts
                 all-experts floor-experts pinned-experts
                 causal-edges active-seeds retracted-seeds hot-stable)))
      (values (causal-expert-trigger-report-causal-active rep)
              (causal-expert-trigger-report-must-pin rep)
              (causal-expert-trigger-report-promote-tier1 rep)
              (causal-expert-trigger-report-safe-evict rep)))))
