;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
(import :std/iter :gerbil-ascent/program/api)

(def (check-rows snapshot name expected)
  (let (rows (relational-program-query snapshot name))
    (unless (and (= (length rows) (length expected))
                 (andmap (lambda (row) (member row rows)) expected))
      (error "wrong policy panel facts" name rows expected))))

;; A single report has one right to an ordered vector. Individual branch
;; subscribers still need the scalar program's separate live grants.
(def (report-program)
  (relational-program
    (relation sealed (row scope revision) '((10 7 2)))
    (relation report (branch epoch row scope revision descriptor) '((1 4 10 7 2 42)))
    (relation live (branch epoch) '((1 4)))
    (relation qualified (descriptor) '((42)))
    (relation admitted (branch epoch row scope revision descriptor))
    (relation planned (branch epoch row descriptor))
    ;; A math ID binds the vocabulary, transformation and reduction contract.
    ;; Distinct grants may demand one physical partition within the same scope.
    (relation global-math (descriptor math) '())
    (relation partition-demand (row scope revision math))
    ;; A family identifies qualified head weights, RMSNorm, arithmetic and
    ;; permission to compute the union in private scratch within this scope.
    (relation projection-family (row scope revision family) '())
    (relation cohort-member (scope family branch epoch row descriptor))
    ;; A physical slot edit is admitted only by the owner of this generation.
    ;; Quiescence is an affirmative receipt from the worker, not a missing fact.
    (relation layout-binding (owner row scope revision generation) '())
    (relation layout-edit (branch epoch row descriptor owner base writes) '())
    (relation layout-idle (owner generation) '())
    (relation current-edit (branch epoch row descriptor owner base writes))
    (relation may-advance-layout (branch epoch row descriptor owner base writes))
    (rule (admitted ?b ?e ?r ?s ?v ?d)
      (report ?b ?e ?r ?s ?v ?d) (live ?b ?e) (sealed ?r ?s ?v) (qualified ?d))
    (rule (planned ?b ?e ?r ?d) (admitted ?b ?e ?r ?s ?v ?d))
    (rule (partition-demand ?r ?s ?v ?m)
      (admitted ?b ?e ?r ?s ?v ?d) (global-math ?d ?m))
    (rule (cohort-member ?s ?f ?b ?e ?r ?d)
      (admitted ?b ?e ?r ?s ?v ?d) (projection-family ?r ?s ?v ?f))
    (rule (current-edit ?b ?e ?r ?d ?w ?g ?n)
      (admitted ?b ?e ?r ?s ?v ?d) (layout-binding ?w ?r ?s ?v ?g)
      (layout-edit ?b ?e ?r ?d ?w ?g ?n) (where (< -1 ?n)))
    (rule (may-advance-layout ?b ?e ?r ?d ?w ?g 0) (current-edit ?b ?e ?r ?d ?w ?g 0))
    (rule (may-advance-layout ?b ?e ?r ?d ?w ?g ?n)
      (current-edit ?b ?e ?r ?d ?w ?g ?n) (layout-idle ?w ?g))
    (limits 64 16384 65536)))
