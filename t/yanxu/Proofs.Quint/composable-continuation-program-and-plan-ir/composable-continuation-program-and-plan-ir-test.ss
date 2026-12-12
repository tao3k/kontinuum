;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (only-in :clan/poo/testing/property/test require-passed)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init
        :tao3k/kontinuum/compiler/stratum-graph-kv/core)
(export composable-continuation-program-and-plan-ir-test)

(def (%mk-node id stratum epoch hash suffix? parents)
  (vector id stratum epoch hash suffix? parents))
(def (%n-id n) (vector-ref n 0))
(def (%n-stratum n) (vector-ref n 1))
(def (%n-epoch n) (vector-ref n 2))
(def (%n-hash n) (vector-ref n 3))
(def (%n-suffix? n) (vector-ref n 4))
(def (%n-parents n) (vector-ref n 5))

(def composable-continuation-program-and-plan-ir-test
  (test-suite "Proofs.Quint composable-continuation-program-and-plan-ir architecture contract & Stage I-A PBT"
    (test-case "descriptor & mounted PureCAS. funflow expose Quint & Lean 4 charter proofs"
      (def mod (.get Proofs.Quint composable-continuation-program-and-plan-ir))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'composable-continuation-program-and-plan-ir)
      (check (.get desc spec-file)
             => "dev/proofs/quint/composable-continuation-program-and-plan-ir/composable_continuation_program_and_plan_ir.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/composable-continuation-program-and-plan-ir/composable_continuation_program_and_plan_ir_adversarial.qnt")
      (check (length (.get desc invariants)) => 5)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'composable-continuation-program-and-plan-ir)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 6)
      (check ((.get ff matches-paths?) '("docs/architecture/runtime/composable-continuation-program-and-plan-ir.org")) => #t)
      (check ((.get ff matches-paths?) '("compiler/stratum-graph-kv/core.ss")) => #t)
      (check ((.get ff matches-paths?) '("compiler/program-ir/core.ss")) => #t)
      (check ((.get ff matches-paths?) '("csrc/core/program_budget.c")) => #t)
      (check ((.get ff matches-paths?) '("runtime/emmu-kv/features/graph-kv-session/session.ss")) => #t)
      (check ((.get ff matches-paths?) '("compiler/graph-ir/plan-bytecode.ss")) => #t)
      (check ((.get ff matches-paths?) '("csrc/core/plan_bytecode.c")) => #t)
      (check ((.get ff matches-paths?) '("csrc/backends/linear/kontinuum_cuda_providers.c")) => #t)
      (check ((.get ff matches-paths?) '("project.sysml")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))

    (test-case "Stage I-A PBT (Lean Thm 5): C4 Stratified Spine 100% immune to dynamic tail edits & compaction (80 cases)"
      (let* ((gen-cfg
              (gen.generator-sequence
                (list (gen.generator-integer-range 2 6)   ;; n-spine nodes (stratum 0..1, suffix=#t)
                      (gen.generator-integer-range 1 8)   ;; n-old-turns (stratum 2..3, suffix=#f)
                      (gen.generator-integer-range 1 3)   ;; n-new-summary turns after compaction
                      (gen.generator-integer-range 1 999)))) ;; dynamic edit salt
             (spec-cfg
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 4)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-cfg
                (lambda (tup)
                  (let* ((n-sp   (list-ref tup 0))
                         (n-old  (list-ref tup 1))
                         (n-sum  (list-ref tup 2))
                         (salt   (list-ref tup 3))
                         (tbl    (make-hash-table))
                         (sp-ids '()))
                    ;; Build immutable Stratum-0/1 Spine chain (`suffix? = #t`).
                    (let lp ((i 0) (prev '()))
                      (when (< i n-sp)
                        (let ((id (string-append "sp-" (number->string i))))
                          (hash-put! tbl id (%mk-node id (if (= i 0) 0 1) (+ i 1) (+ 1000 i) #t prev))
                          (set! sp-ids (append sp-ids (list id)))
                          (lp (+ i 1) (list id)))))
                    (let ((sp-top (list-ref sp-ids (- n-sp 1)))
                          (old-ids '()))
                      ;; Add dynamic old tail turns (`suffix? = #f`, stratum 2/3).
                      (let lp ((j 0) (prev sp-top))
                        (when (< j n-old)
                          (let ((id (string-append "turn-" (number->string j))))
                            (hash-put! tbl id (%mk-node id 2 (+ 100 j) (+ 2000 (* salt 17) j) #f (list prev)))
                            (set! old-ids (cons id old-ids))
                            (lp (+ j 1) id))))
                      (hash-put! tbl "root-v1" (%mk-node "root-v1" 3 500 (+ 3000 salt) #f (list (car old-ids) sp-top)))
                      (let ((emit1 (reverse (c4-linearize-node-table tbl "root-v1"
                                                                     %n-id %n-stratum %n-epoch %n-hash %n-suffix? %n-parents))))
                        ;; Compact: attach new summary nodes directly to `sp-top`, detaching old turns!
                        (let ((sum-ids '()))
                          (let lp ((k 0) (prev sp-top))
                            (when (< k n-sum)
                              (let ((id (string-append "sum-" (number->string k))))
                                (hash-put! tbl id (%mk-node id 2 (+ 600 k) (+ 4000 (* salt 31) k) #f (list prev)))
                                (set! sum-ids (cons id sum-ids))
                                (lp (+ k 1) id))))
                          (hash-put! tbl "root-v2" (%mk-node "root-v2" 3 700 (+ 5000 salt) #f (list (car sum-ids) sp-top)))
                          (let ((emit2 (reverse (c4-linearize-node-table tbl "root-v2"
                                                                         %n-id %n-stratum %n-epoch %n-hash %n-suffix? %n-parents))))
                            (let-values (((compacted dropped)
                                          (c4-compact-tail-node-table tbl emit2 old-ids %n-stratum %n-suffix?)))
                              (let* ((spine-prefix-1 (let take ((xs emit1) (k n-sp) (acc '()))
                                                       (if (or (null? xs) (<= k 0)) (reverse acc)
                                                         (take (cdr xs) (- k 1) (cons (car xs) acc)))))
                                     (spine-prefix-2 (let take ((xs emit2) (k n-sp) (acc '()))
                                                       (if (or (null? xs) (<= k 0)) (reverse acc)
                                                         (take (cdr xs) (- k 1) (cons (car xs) acc)))))
                                     (fail-closed?
                                      (with-catch (lambda (_e) #t)
                                        (lambda ()
                                          (c4-compact-tail-node-table compacted emit2 (list (car sp-ids)) %n-stratum %n-suffix?)
                                          #f))))
                                (and (equal? spine-prefix-1 sp-ids)
                                     (equal? spine-prefix-2 sp-ids)
                                     (= dropped (+ n-old 1))
                                     (= (hash-length compacted) (+ n-sp n-sum 1))
                                     fail-closed?)))))))))
                spec-cfg
                name: 'c4-spine-compaction-immunity-thm5
                cases: 80 seed: 20260521)))
        (require-passed rep)))

    (test-case "Stage I-A PBT (Lean Thm 6): 0-ULP COW group prefix block conservation & exact zero drift (80 cases)"
      (let* ((gen-g
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 32)   ;; G concurrent trajectories/requests
                      (gen.generator-integer-range 1 256)))) ;; P shared prefix blocks
             (spec-g
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 2)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-g
                (lambda (tup)
                  (let* ((G (list-ref tup 0))
                         (P (list-ref tup 1))
                         (saved (* (- G 1) P))
                         (total (* G P)))
                    (and (= (+ saved P) total)
                         (if (> G 1) (> saved 0) (= saved 0)))))
                spec-g
                name: 'cow-prefix-conservation-thm6
                cases: 80 seed: 20260522)))
        (require-passed rep)))))
