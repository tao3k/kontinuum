;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Temporal Causality x Live `:gerbil-ascent` Semi-Naive Datalog
;;; Expert Trigger Engine (`runtime/wavefront/expert-trigger.ss`).
;;;
;;; Pure domain module (ZERO `server/`, ZERO HTTP, ZERO C11 dependency):
;;;   - Models bi-temporal causal transitions (`causal_edge`), valid-time active
;;;     seeds (`active_seed`), bi-temporal retractions (`retracted_seed` ->
;;;     transitive `retracted_cone`), immutable `floor_expert`, active/parked
;;;     `pinned_expert`, and cross-wave valid-time `hot_stable` experts.
;;;   - Uses stratified negation (`not`) to guarantee Lean 4 Theorem 16:
;;;     `safe_evict` is strictly disjoint from `must_pin ∪ causal_active`.

(import :std/sync/atomic
        :tao3k/kontinuum/std/ops/completion-gate
        :gerbil-ascent/program/api
        (only-in :tao3k/kontinuum/runtime/wavefront/causal-spec register-causal-expert-analyzer!))

(export (struct-out causal-expert-trigger-report)
        ascent-analyze-causal-experts
        ascent-analyze-causal-experts-int
        run-causal-expert-analyzer
        run-causal-expert-analyzer-int)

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

   (limits 8192 32768 65536)))

(def %causal-ascent-mu (make-completion-fifo-gate 'kont-causal-expert-ascent))
(def %causal-ascent-prog-box (make-atomic-box #f))
(def %causal-ascent-sess-box (make-atomic-box #f))

;; Reuse ONE compiled `:gerbil-ascent` session under `%causal-ascent-mu` so
;; `relational-program-transaction!` replaces EDB tables in ~3-6 ms instead of
;; paying ~45-85 ms per turn to recreate a brand-new program session.
(def (%get-causal-expert-session-locked)
  (or (atomic-box-ref %causal-ascent-sess-box (memory-order acquire))
      (let* ((p (or (atomic-box-ref %causal-ascent-prog-box (memory-order acquire))
                    (let ((np (%make-causal-expert-trigger-program)))
                      (atomic-box-set! %causal-ascent-prog-box np (memory-order release))
                      np)))
             (s (relational-open-program-session p)))
        (atomic-box-set! %causal-ascent-sess-box s (memory-order release))
        s)))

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
         (res       (with-completion-fifo-gate %causal-ascent-mu
                      (let ((sess (%get-causal-expert-session-locked)))
                        (relational-program-transaction!
                          sess
                          `((expert_node    . ,node-rows)
                            (floor_expert   . ,flr-rows)
                            (pinned_expert  . ,pin-rows)
                            (causal_edge    . ,edg-rows)
                            (active_seed    . ,act-rows)
                            (retracted_seed . ,ret-rows)
                            (hot_stable     . ,hot-rows)))
                        (relational-program-session-run sess))))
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
      edb-cnt)))

(def (%dedup-fixnums (xs : :list)) => :list
  (let ((seen (make-hash-table-eq)))
    (let lp ((rest xs) (acc '()))
      (if (null? rest)
        (reverse acc)
        (let ((x (car rest)))
          (if (or (not (fixnum? x)) (hash-key? seen x))
            (lp (cdr rest) acc)
            (begin
              (hash-put! seen x #t)
              (lp (cdr rest) (cons x acc)))))))))

;; Single-session integer-keyed stratified Datalog analysis (eliminates per-layer
;; session setup and symbol-table interning across multi-layer reclamation).
(def (ascent-analyze-causal-experts-int (expert-keys : :list)
                                        (floor-keys : :list)
                                        (pinned-keys : :list := '())
                                        (causal-edges : :list := '())
                                        (active-seeds : :list := '())
                                        (retracted-seeds : :list := '())
                                        (stable-hot-keys : :list := '()))
  => causal-expert-trigger-report
  (let* ((node-rows (map (lambda (k) (list (:- k :fixnum))) expert-keys))
         (flr-rows  (map (lambda (k) (list (:- k :fixnum))) floor-keys))
         (pin-rows  (map (lambda (k) (list (:- k :fixnum))) pinned-keys))
         (edg-rows  (map (lambda (e) (list (:- (car e) :fixnum) (:- (cdr e) :fixnum))) causal-edges))
         (act-rows  (map (lambda (k) (list (:- k :fixnum))) active-seeds))
         (ret-rows  (map (lambda (k) (list (:- k :fixnum))) retracted-seeds))
         (hot-rows  (map (lambda (k) (list (:- k :fixnum))) stable-hot-keys))
         (edb-cnt   (fx+ (length node-rows) (length flr-rows) (length pin-rows)
                         (length edg-rows) (length act-rows) (length ret-rows) (length hot-rows)))
         (res       (with-completion-fifo-gate %causal-ascent-mu
                      (let ((sess (%get-causal-expert-session-locked)))
                        (relational-program-transaction!
                          sess
                          `((expert_node    . ,node-rows)
                            (floor_expert   . ,flr-rows)
                            (pinned_expert  . ,pin-rows)
                            (causal_edge    . ,edg-rows)
                            (active_seed    . ,act-rows)
                            (retracted_seed . ,ret-rows)
                            (hot_stable     . ,hot-rows)))
                        (relational-program-session-run sess))))
         (q-keys
          (lambda (rel)
            (%dedup-fixnums
              (map (lambda (row) (:- (car row) :fixnum))
                   (relational-program-query res rel))))))
    (make-causal-expert-trigger-report
      (q-keys 'causal_active)
      (q-keys 'retracted_cone)
      (q-keys 'must_pin)
      (q-keys 'trigger_prefetch)
      (q-keys 'promote_tier1)
      (q-keys 'safe_evict)
      edb-cnt)))

;; Register `:gerbil-ascent` analyzer hook with `runtime/wavefront/causal-spec.ss`
;; (co-located inside `Runtime.decode`).
(def (run-causal-expert-analyzer all-experts floor-experts pinned-experts causal-edges active-seeds retracted-seeds hot-stable)
  (let ((rep (ascent-analyze-causal-experts
               all-experts floor-experts pinned-experts
               causal-edges active-seeds retracted-seeds hot-stable)))
    (values (causal-expert-trigger-report-causal-active rep)
            (causal-expert-trigger-report-must-pin rep)
            (causal-expert-trigger-report-promote-tier1 rep)
            (causal-expert-trigger-report-safe-evict rep))))

(def (run-causal-expert-analyzer-int all-k flr-k pin-k edges act-k ret-k hot-k)
  (let ((rep (ascent-analyze-causal-experts-int
               all-k flr-k pin-k edges act-k ret-k hot-k)))
    (values (causal-expert-trigger-report-causal-active rep)
            (causal-expert-trigger-report-must-pin rep)
            (causal-expert-trigger-report-promote-tier1 rep)
            (causal-expert-trigger-report-safe-evict rep))))

(register-causal-expert-analyzer! run-causal-expert-analyzer)
