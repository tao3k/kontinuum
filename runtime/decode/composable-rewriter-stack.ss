;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative C4-Ordered Composable Rewriter Stack (`runtime/decode/composable-rewriter-stack.ss`).
;;;
;;; Matches `dev/proofs/lean/persistent-cps-mimo/FourDimComposedServingSafety.lean`
;;; (`LeanPoo.C4.VerifiedOrder` + Theorems 5..11 + `[RED-NEG 36..38]`).
;;;
;;; Guarantees canonical evaluation order regardless of enable/disable order:
;;;   1. `super32`              (Dim 1A: `GQA_ATTN` IEEE-754 annihilation at `B = 1`)
;;;   2. `persistent-megakernel`(Dim 2: `Q4_0_GPU` 256t / raw `Q4_0` 128t PVM at `B = 1`)
;;;   3. `q4gpu-arena`          (Base `Q4_0_GPU` Pareto arena for residual `B = 1` & MIMO `B >= 2`)
;;;   4. `caller-external`      (Any pre-existing caller rewriter installed before C4 stack)
;;;
;;; Strictly ZERO C/FFI, ZERO raw mutex, ZERO new CLI flags or env vars.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        "graph-dispatch-encoder.ss"
        "gpu-native-weight-arena.ss"
        "super32-graph-rewriter.ss"
        "super-topm-rewriter.ss"
        "persistent-megakernel-rewriter.ss")

(export
  (struct-out c4-rewriter-stack)
  create-c4-rewriter-stack
  c4-rewriter-stack-sync!
  c4-rewriter-stack-set-q4gpu!
  c4-rewriter-stack-set-pvm!
  c4-rewriter-stack-set-super32!
  c4-rewriter-stack-set-super-topm!
  c4-rewriter-stack-q4gpu-arena
  c4-rewriter-stack-active-layers
  c4-rewriter-stack-with-pvm-suspended
  C4RewriterStack.)

(defstruct c4-rewriter-stack
  (external-prev    ;; saved external `(tag . fn)` or `#f`
   external-pre-sub ;; saved external pre-submit `(tag . fn)` or `#f`
   q4gpu-entry      ;; `#f` or `(vector arena mode min-b max-b)`
   pvm-bank         ;; `#f` or `persistent-megakernel-bank`
   super32-bank     ;; `#f` or `super32-layer-bank`
   super-topm-bank  ;; `#f` or `super-topm-bank`
   (installed? : :boolean))
  final: #t
  id: tao3k/kontinuum#c4-rewriter-stack)

(def (create-c4-rewriter-stack) => c4-rewriter-stack
  (make-c4-rewriter-stack #f #f #f #f #f #f #f))

;; Restore raw op-rewriter and pre-submit hooks onto `tenc`.
(def (%restore-raw-rewriter! (tenc : graph-tape-encoder) prev prev-ps) => :void
  (if prev
    (graph-tape-set-op-rewriter! tenc (car prev) (cdr prev))
    (graph-tape-clear-op-rewriter! tenc))
  (if prev-ps
    (graph-tape-set-pre-submit-hook! tenc (car prev-ps) (cdr prev-ps))
    (graph-tape-clear-pre-submit-hook! tenc))
  (graph-tape-invalidate-tapes! tenc)
  (void))

;; Deterministically rebuild `tenc`'s op-rewriter chain in strict canonical C4 order:
;; bottom-up install: `external-prev` -> `q4gpu-arena` -> `persistent-megakernel` -> `super32`
;; => top-down dispatch order: `super32` -> `persistent-megakernel` -> `q4gpu-arena` -> `external-prev`.
(def (c4-rewriter-stack-sync! (stack : c4-rewriter-stack)
                              (tenc : graph-tape-encoder)) => :void
  (using (st stack :- c4-rewriter-stack)
    (let ((any-active? (and (or st.q4gpu-entry st.pvm-bank st.super32-bank st.super-topm-bank) #t)))
      ;; Never disturb a caller-owned rewriter on `tenc` if this stack has
      ;; never been activated and still has zero active layers.
      (when (or any-active? st.installed?)
        ;; Capture any pre-existing external caller rewriter on initial activation
        (when (and any-active? (not st.installed?))
          (set! st.external-prev (graph-tape-encoder-op-rewriter tenc))
          (set! st.external-pre-sub (graph-tape-encoder-pre-submit-hook tenc))
          (set! st.installed? #t))
        ;; Always reset to `external-prev` / `external-pre-sub` first, then layer bottom-up
        (%restore-raw-rewriter! tenc st.external-prev st.external-pre-sub)
        (if (not any-active?)
          (begin
            (set! st.external-prev #f)
            (set! st.external-pre-sub #f)
            (set! st.installed? #f))
          (begin
            (when (vector? st.q4gpu-entry)
              (let ((q4 (:- st.q4gpu-entry :vector)))
                (q4gpu-arena-install-rewriter!
                  (:- (vector-ref q4 0) q4gpu-weight-arena)
                  tenc
                  (vector-ref q4 1)
                  (vector-ref q4 2)
                  (vector-ref q4 3))))
            (when (persistent-megakernel-bank? st.pvm-bank)
              (persistent-megakernel-bank-install-rewriter!
                tenc (:- st.pvm-bank persistent-megakernel-bank)))
            (when (super32-layer-bank? st.super32-bank)
              (super32-layer-bank-install-rewriter!
                tenc (:- st.super32-bank super32-layer-bank)))
            (when (super-topm-bank? st.super-topm-bank)
              (super-topm-bank-install-rewriter!
                tenc (:- st.super-topm-bank super-topm-bank))))))))
  (void))

(def (c4-rewriter-stack-set-q4gpu! (stack : c4-rewriter-stack)
                                   (tenc : graph-tape-encoder)
                                   arena
                                   mode:  (mode : :symbol := 'pareto-f32)
                                   min-b: (min-b : :fixnum := 1)
                                   max-b: (max-b : :fixnum := 64)) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.q4gpu-entry
      (if (q4gpu-weight-arena? arena)
        (vector arena mode min-b max-b)
        #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-pvm! (stack : c4-rewriter-stack)
                                 (tenc : graph-tape-encoder)
                                 bank) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.pvm-bank (if (persistent-megakernel-bank? bank) bank #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-super32! (stack : c4-rewriter-stack)
                                     (tenc : graph-tape-encoder)
                                     bank) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.super32-bank (if (super32-layer-bank? bank) bank #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-set-super-topm! (stack : c4-rewriter-stack)
                                        (tenc : graph-tape-encoder)
                                        bank) => :void
  (using (st stack :- c4-rewriter-stack)
    (set! st.super-topm-bank (if (super-topm-bank? bank) bank #f))
    (c4-rewriter-stack-sync! stack tenc)))

(def (c4-rewriter-stack-q4gpu-arena (stack : c4-rewriter-stack))
  (using (st stack :- c4-rewriter-stack)
    (and (vector? st.q4gpu-entry) (vector-ref (:- st.q4gpu-entry :vector) 0))))

(def (c4-rewriter-stack-active-layers (stack : c4-rewriter-stack)) => :list
  (using (st stack :- c4-rewriter-stack)
    (let ((acc '()))
      (when st.external-prev (set! acc (cons 'caller-external acc)))
      (when (vector? st.q4gpu-entry) (set! acc (cons 'q4gpu-arena acc)))
      (when (persistent-megakernel-bank? st.pvm-bank) (set! acc (cons 'persistent-megakernel acc)))
      (when (super32-layer-bank? st.super32-bank) (set! acc (cons 'super32 acc)))
      (when (super-topm-bank? st.super-topm-bank) (set! acc (cons 'super-topm acc)))
      acc)))

;; Temporarily suspend ONLY the `persistent-megakernel` layer while preserving
;; `super32`, `q4gpu-arena`, and `caller-external` in canonical C4 order
;; (Lean Theorem 9 `c4_stack_autotune_baseline_preserves_siblings`).
(def (c4-rewriter-stack-with-pvm-suspended (stack : c4-rewriter-stack)
                                           (tenc : graph-tape-encoder)
                                           thunk)
  (using (st stack :- c4-rewriter-stack)
    (let ((saved st.pvm-bank))
      (dynamic-wind
        (lambda ()
          (set! st.pvm-bank #f)
          (c4-rewriter-stack-sync! stack tenc))
        thunk
        (lambda ()
          (set! st.pvm-bank saved)
          (c4-rewriter-stack-sync! stack tenc))))))

(.def (C4RewriterStack. self [AlgorithmEngineBase.])
  feature-name:        'declarative-c4-rewriter-stack
  implementation-name: 'canonical-super32-pvm-q4gpu-c4-stack
  zero-ulp-exact?:     #t
  create:              create-c4-rewriter-stack
  sync!:               c4-rewriter-stack-sync!
  active-layers:       c4-rewriter-stack-active-layers)
