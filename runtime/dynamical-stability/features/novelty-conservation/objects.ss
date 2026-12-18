;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature: Open-World Stratified `EMUU-KV` Novelty Conservation (`ADS-3`)
;;; (`runtime/dynamical-stability/features/novelty-conservation/objects.ss`).
;;;
;;; Open-World POO Extensibility Design (ZERO hardcoded 2-zone namespace):
;;;   - Rather than hardcoding a binary `Zone-0 / Zone-1` split in the namespace,
;;;     each `EMUU-KV` stratum (e.g. `'prompt-anchor`, `'repo-fact`, `'tool-evidence`,
;;;     `'think-scratchpad`, `'generated-tail`, or ANY caller-defined stratum symbol)
;;;     binds to a composable POO `StratumNoveltyPolicy.` prototype:
;;;       * `ImmutableStratumNovelty.`   — always `1024/1024` unity (anchor immunity, `ADS-3a`)
;;;       * `RollingTailStratumNovelty.` — bounded `O(W_rec)` rolling-window attenuation ONLY
;;;                                        when `run-len >= min-period-run` (`ADS-3b`, ZERO `O(K^2)`)
;;;   - `StratifiedNoveltyPolicy.` resolves arbitrary `N >= 1` strata via open POO dispatch
;;;     (fail-safe default: immutable `1024/1024` for unknown/protected strata so new anchor
;;;     strata can NEVER be accidentally evicted!).
;;;   - `EnableNoveltyConservation` decorates any eviction/residency POO prototype via
;;;     `(:: self inherited)` with zero `std/` pollution (`ADS-9`).

(import (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/runtime/dynamical-stability/types
        :tao3k/kontinuum/runtime/dynamical-stability/features/budget-envelope/objects)

(declare (block) (standard-bindings) (extended-bindings))

(export
  emuu-effective-utility
  compute-rolling-tail-novelty-q10
  stratum-novelty-q10
  classify-prefix-boundary-stratum
  StratumNoveltyPolicy.
  ImmutableStratumNovelty.
  RollingTailStratumNovelty.
  make-stratified-novelty-policy
  StratifiedNoveltyPolicy.
  EnableNoveltyConservation
  NoveltyConservationExports
  EnableNoveltyConservationFeature)

;; Bit-identical to Lean 4 `emuuEffectiveUtility` (`ADS-3a`, `ADS-3b`).
(def (emuu-effective-utility
       (base-util : :fixnum)
       (novelty-q10 : :fixnum)) => :fixnum
  (:- (quotient (* (fxmax 0 base-util) (fxmax 0 novelty-q10)) +ads-q10-scale+) :fixnum))

;; Bounded `O(W_rec)` rolling tail novelty estimator (`Q10 = 0..1024`) comparing block
;; `block-idx`'s 64-bit signature in `block-sigs` (`u64vector`) against at most
;; `rolling-tail-window` immediately preceding blocks within the same stratum span
;; `[stratum-start-block .. block-idx)`. Strictly ZERO `O(K^2)` global scans (`RED-NEG-ADS-5`).
(def (compute-rolling-tail-novelty-q10
       (block-sigs : :u64vector)
       (stratum-start-block : :fixnum)
       (block-idx : :fixnum)
       (rolling-tail-window : :fixnum)) => :fixnum
  (if (or (fx<= block-idx stratum-start-block)
          (fx<= rolling-tail-window 0))
    +ads-q10-scale+
    (let* ((sig-k (u64vector-ref block-sigs block-idx))
           (lo    (fxmax stratum-start-block (fx- block-idx rolling-tail-window))))
      (let lp ((j (fx- block-idx 1)) (min-d 64))
        (if (fx< j lo)
          ;; Scale 64-bit Hamming distance `min-d in [0..64]` into `Q10 = [0..1024]` (`16 * min-d`).
          (fxmin +ads-q10-scale+ (fx* min-d 16))
          (let ((d (bit-count (bitwise-xor sig-k (u64vector-ref block-sigs j)))))
            (lp (fx- j 1) (if (fx< d min-d) d min-d))))))))

;; Base open-world POO prototype for any single stratum's novelty policy.
(.def StratumNoveltyPolicy.
  stratum-kind:  'generic-immutable
  immutable?:    #t
  novelty-q10:   (lambda (run-len min-period-run tail-nov-q10) +ads-q10-scale+))

;; Anchor/Fact/Tool stratum policy (`ADS-3a`): unconditionally preserves `1024/1024` utility.
(.def (ImmutableStratumNovelty. self [StratumNoveltyPolicy.])
  stratum-kind:  'immutable-anchor
  immutable?:    #t
  novelty-q10:   (lambda (run-len min-period-run tail-nov-q10) +ads-q10-scale+))

;; Active-generation / scratchpad stratum policy (`ADS-3b`): preserves `1024/1024` during
;; healthy generation (`run-len < min-period-run`), attenuating ONLY contiguous periodic clones.
(.def (RollingTailStratumNovelty. self [StratumNoveltyPolicy.])
  stratum-kind:  'rolling-tail-periodic
  immutable?:    #f
  novelty-q10:   (lambda (run-len min-period-run tail-nov-q10)
                   (if (fx< run-len min-period-run)
                     +ads-q10-scale+
                     (fxmin (fxmax 0 tail-nov-q10) +ads-q10-scale+))))

;; Open-world dispatcher: resolves `stratum-id` in an extensible alist/registry of
;; `(stratum-symbol . StratumNoveltyPolicy-prototype)`. Any unregistered stratum fails safe
;; to `ImmutableStratumNovelty.` (`1024/1024`), preventing accidental anchor eviction!
(def (%lookup-stratum-policy (registry : :list) (stratum-id : :symbol))
  (let ((hit (assq stratum-id registry)))
    (if hit (cdr hit) ImmutableStratumNovelty.)))

;; Evaluates novelty `Q10` for any open-world `stratum-id` under `registry`.
(def (stratum-novelty-q10
       (registry : :list)
       (stratum-id : :symbol)
       (run-len : :fixnum)
       (min-period-run : :fixnum)
       (tail-nov-q10 : :fixnum)) => :fixnum
  (let* ((pol (%lookup-stratum-policy registry stratum-id))
         (fn  (.@ pol novelty-q10)))
    (:- (fn run-len min-period-run tail-nov-q10) :fixnum)))

;; Convenience prefix-boundary classifier for the minimal 2-stratum special case
;; (`block-idx < gen-start-block` -> `'prompt-anchor`, else `'generated-tail`).
;; Multi-stratum callers pass their own richer stratum symbols directly!
(def (classify-prefix-boundary-stratum
       (gen-start-block : :fixnum)
       (block-idx : :fixnum)) => :symbol
  (if (fx< block-idx gen-start-block)
    'prompt-anchor
    'generated-tail))

;; Default open-world stratum registry covering Kontinuum's canonical strata; callers can
;; extend or override any stratum via `(.@ policy register-stratum)`.
(def +default-stratum-novelty-registry+
  (list (cons 'prompt-anchor    ImmutableStratumNovelty.)
        (cons 'system-anchor    ImmutableStratumNovelty.)
        (cons 'repo-fact        ImmutableStratumNovelty.)
        (cons 'tool-evidence    ImmutableStratumNovelty.)
        (cons 'generated-tail   RollingTailStratumNovelty.)
        (cons 'think-scratchpad RollingTailStratumNovelty.)))

;; Constructs an extensible POO `StratifiedNoveltyPolicy` object bound to an open-world
;; stratum registry (defaulting to `+default-stratum-novelty-registry+`).
(def (make-stratified-novelty-policy (registry : :list := +default-stratum-novelty-registry+))
  (.o (feature-name := 'dynamical-stability-novelty-conservation)
      (implementation-name := 'open-world-stratified-poo-novelty-conservation)
      (stratum-registry := registry)
      (register-stratum :=
        (lambda (stratum-id policy-proto)
          (make-stratified-novelty-policy (cons (cons stratum-id policy-proto) registry))))
      (policy-for :=
        (lambda (stratum-id) (%lookup-stratum-policy registry stratum-id)))
      (novelty-q10 :=
        (lambda (stratum-id run-len min-period-run tail-nov-q10)
          (stratum-novelty-q10 registry stratum-id run-len min-period-run tail-nov-q10)))
      (effective-utility :=
        (lambda (base-util stratum-id run-len min-period-run tail-nov-q10)
          (emuu-effective-utility
            base-util
            (stratum-novelty-q10 registry stratum-id run-len min-period-run tail-nov-q10))))
      (rolling-tail-novelty-q10 := compute-rolling-tail-novelty-q10)))

(def StratifiedNoveltyPolicy.
  (make-stratified-novelty-policy +default-stratum-novelty-registry+))

;; Native POO Mixin decorating any eviction/residency prototype via `(:: self inherited)`
;; with an arbitrary open-world `StratifiedNoveltyPolicy` and validated `ADS-8` budget.
(def (EnableNoveltyConservation
       (inherited :~ object?)
       (budget : dynamic-stability-budget)
       (policy :~ object? := StratifiedNoveltyPolicy.))
  (validate-dynamic-stability-budget! budget)
  (let ((nov-fn (.@ policy novelty-q10)))
    (.o (:: self inherited)
        (feature-name := 'stratified-novelty-emuu-eviction)
        (implementation-name := 'open-world-stratified-poo-novelty-conservation)
        (stability-budget := budget)
        (novelty-policy := policy)
        (register-stratum :=
          (lambda (stratum-id policy-proto)
            (let ((next-pol ((.@ policy register-stratum) stratum-id policy-proto)))
              (EnableNoveltyConservation inherited budget next-pol))))
        (novelty-q10 :=
          (lambda (stratum-id run-len tail-nov-q10)
            (nov-fn stratum-id run-len budget.min-period-run tail-nov-q10)))
        (score-block-utility :=
          (lambda (base-util stratum-id run-len tail-nov-q10)
            (emuu-effective-utility
              base-util
              (nov-fn stratum-id run-len budget.min-period-run tail-nov-q10))))
        (rolling-tail-novelty-q10 :=
          (lambda (block-sigs stratum-start-block block-idx)
            (compute-rolling-tail-novelty-q10
              block-sigs stratum-start-block block-idx budget.rolling-tail-window))))))

(def NoveltyConservationExports
  (.o (feature := 'dynamical-stability-novelty-conservation)
      (implementation := 'open-world-stratified-poo-novelty-conservation)
      (library := 'tao3k/kontinuum/runtime/dynamical-stability/features/novelty-conservation/interface)
      (novelty-prototype := StratifiedNoveltyPolicy.)
      (base-stratum-policy := StratumNoveltyPolicy.)
      (immutable-stratum := ImmutableStratumNovelty.)
      (rolling-tail-stratum := RollingTailStratumNovelty.)
      (make-policy := make-stratified-novelty-policy)
      (decorate-eviction := EnableNoveltyConservation)
      (stratum-novelty-q10 := stratum-novelty-q10)
      (emuu-effective-utility := emuu-effective-utility)
      (rolling-tail-novelty-q10 := compute-rolling-tail-novelty-q10)
      (classify-prefix-boundary := classify-prefix-boundary-stratum)))

(def (EnableNoveltyConservationFeature (inherited :~ object?))
  (.o (:: self inherited)
      (novelty-conservation := NoveltyConservationExports)))
