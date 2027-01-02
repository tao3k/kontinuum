;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-schedule/ordered-egraph-cps-mimo.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/tile-schedule/ordered-egraph-cps-mimo)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def (%phase-sym code)
  (case code
    ((1) 'dense-projection)
    ((2) 'attention-or-gdn)
    (else 'routed-moe)))

(def (%make-sample-egraph)
  (let* ((eg (make-ordered-tile-egraph))
         (root (egraph-add-expr!
                 eg
                 '(epilogue-swiglu
                    (tile-mma-ordered spine-0 row-major
                      (prologue-rmsnorm (tile-load act row-major 24 4096) 20 4096)
                      (tile-load wgt row-major 20 4096)
                      32 8192)
                    (tile-load up row-major 20 4096)
                    28 4096))))
    (values eg root)))

(.def (OrderedEgraphCpsMimoSpec. @ ConformanceFunflowSpec.)
  target-name:          "ordered-egraph-cps-mimo-zero-ulp-safety"
  source-path:          "kernel/tile-schedule/ordered-egraph-cps-mimo.ss"
  boundary-probe-id:    "ordered-egraph-cps-mimo-zero-ulp-safety:affine-egraph-cps-ring-mimo-and-cartridge-bounds"
  concurrency-probe-id: "ordered-egraph-cps-mimo-zero-ulp-safety:concurrent-8thread-egraph-cps-and-mimo-storm"
  attack-probe-id:      "ordered-egraph-cps-mimo-zero-ulp-safety:attack:inverted-interval-neg-mimo-row-or-bogus-phase-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((ph  (%phase-sym (cf-jint (cf-jref st "phaseCode"))))
           (pr  (cf-jint (cf-jref st "primaryRows")))
           (tot (cf-jint (cf-jref st "totalRows")))
           (tgs (cf-jint (cf-jref st "launchedTgs")))
           (sl  (cf-jint (cf-jref st "sliceUs")))
           (cb  (cf-jint (cf-jref st "cartridgeBytes")))
           (ka  (cf-jint (cf-jref st "kAnon")))
           (extra (fx- tot pr))
           (mres (schedule-phase-split-mimo-wave ph pr extra 0 0 0 #b1010 #b1111))
           (cres (admit-epistemic-trace-cartridge cb 0 ka #t)))
      (cf-assert-true! "replay-mimo-ok" (.@ mres admitted?))
      (cf-assert-eq! "replay-mimo-rows" (.@ mres active-mma-rows) tot)
      (cf-assert-true! "replay-cart-ok" (.@ cres admitted?))
      (let-values (((eg root) (%make-sample-egraph)))
        (let* ((merges (egraph-saturate-ordered-zero-ulp! eg))
               (cps (compile-egraph-to-cps-megakernel eg root 16 2 tgs #f #t 3 4 sl)))
          (cf-assert-true! "replay-merges-pos" (fx> merges 0))
          (cf-assert-true! "replay-cps-ok" (.@ cps admitted?))
          (cf-assert-true! "replay-ring-handoff" (verify-agx-ticketed-ring-handoff 3 4 3 4 #t))))))

  boundary-check!:
  (lambda ()
    ;; 1. IEEE-754 non-associativity witness & f32-round finite guard
    (let ((w (witness-ieee-f32-non-associativity)))
      (cf-assert-true! "ieee-nonassoc" (.@ w strictly-unequal?)))
    (cf-assert-rejects! "f32-round-nan" (lambda () (f32-round +nan.0)))
    (cf-assert-rejects! "f32-round-inf" (lambda () (f32-round +inf.0)))

    ;; 2. Directed-affine & annihilation guards
    (let ((q    (f32vector 1.0 -1.0 0.5 0.5))
          (kmin (f32vector -2.0 1.0 -1.0 -1.0))
          (kmax (f32vector -1.0 2.0 0.0 0.0))
          (o-ok (f32vector 2.0 2.0 2.0 2.0))
          (o-sm (f32vector 0.1 2.0 2.0 2.0)))
      (let ((b (compute-directed-affine-vs-isotropic-upper q kmin kmax)))
        (cf-assert-true! "affine-tighter" (< (.@ b directed-affine-upper) (.@ b isotropic-cs-upper))))
      (let ((g-ok (evaluate-super-affine-ieee-annihilation q kmin kmax 1.0 40.0 o-ok 4 #t))
            (g-flr (evaluate-super-affine-ieee-annihilation q kmin kmax 1.0 40.0 o-sm 4 #t))
            (g-tie (evaluate-super-affine-ieee-annihilation q kmin kmax 1.0 40.0 o-ok 4 #f))
            (step  (execute-super-affine-attention-step
                     q (list (f32vector -1.5 1.5 -0.5 -0.5)) (list (f32vector 0.5 0.5 0.5 0.5))
                     kmin kmax 1.0 40.0 o-ok 4 #t)))
        (cf-assert-true! "annih-skip-ok" (.@ g-ok skip-v-block?))
        (cf-assert-false! "annih-floor-blocks" (.@ g-flr skip-v-block?))
        (cf-assert-false! "annih-tie-blocks" (.@ g-tie skip-v-block?))
        (cf-assert-true! "step-bit-exact" (.@ step bit-exact-f32?)))
      ;; Hardened fail-closed rejections
      (cf-assert-rejects! "affine-empty"
        (lambda () (compute-directed-affine-vs-isotropic-upper (make-f32vector 0) (make-f32vector 0) (make-f32vector 0))))
      (cf-assert-rejects! "affine-mismatch"
        (lambda () (compute-directed-affine-vs-isotropic-upper q (f32vector 0.0) kmax)))
      (cf-assert-rejects! "affine-inverted-interval"
        (lambda () (compute-directed-affine-vs-isotropic-upper q (f32vector 2.0 1.0 0.0 0.0) (f32vector 1.0 2.0 0.0 0.0))))
      (cf-assert-rejects! "affine-nan"
        (lambda () (compute-directed-affine-vs-isotropic-upper (f32vector +nan.0 1.0 0.0 0.0) kmin kmax)))
      (cf-assert-rejects! "annih-neg-vabs"
        (lambda () (evaluate-super-affine-ieee-annihilation q kmin kmax -1.0 40.0 o-ok 4 #t)))
      (cf-assert-rejects! "annih-empty-o"
        (lambda () (evaluate-super-affine-ieee-annihilation q kmin kmax 1.0 40.0 (make-f32vector 0) 4 #t)))
      (cf-assert-rejects! "annih-nonbool-tie"
        (lambda () (evaluate-super-affine-ieee-annihilation q kmin kmax 1.0 40.0 o-ok 4 'yes)))
      (cf-assert-rejects! "annih-zero-rem"
        (lambda () (evaluate-super-affine-ieee-annihilation q kmin kmax 1.0 40.0 o-ok 0 #t))))

    ;; 3. E-Graph rewrite rules, saturation, CPS lowering & ring handoff
    (let-values (((eg root) (%make-sample-egraph)))
      (cf-assert-false! "reject-fp-reassoc" (.@ (egraph-propose-rewrite! eg 'fp-reassociate-reduction) admitted?))
      (cf-assert-false! "reject-fma-contract" (.@ (egraph-propose-rewrite! eg 'unguarded-fma-contraction) admitted?))
      (cf-assert-true! "admit-soa-load" (.@ (egraph-propose-rewrite! eg 'soa-coalesced-load) admitted?))
      (cf-assert-true! "admit-fuse-rms" (.@ (egraph-propose-rewrite! eg 'fuse-rmsnorm-into-ordered-mma) admitted?))
      (cf-assert-false! "reject-unknown-rule" (.@ (egraph-propose-rewrite! eg 'bogus) admitted?))
      (let* ((c0 (.@ (egraph-extract-best eg root) cost))
             (m  (egraph-saturate-ordered-zero-ulp! eg))
             (c1 (.@ (egraph-extract-best eg root) cost)))
        (cf-assert-true! "sat-merged" (fx> m 0))
        (cf-assert-true! "sat-strictly-cheaper" (fx< c1 c0)))
      ;; CPS megakernel fail-closed checks
      (cf-assert-false! "cps-oversubscribed" (.@ (compile-egraph-to-cps-megakernel eg root 16 2 33 #f #t 1 4 500) admitted?))
      (cf-assert-false! "cps-no-fence" (.@ (compile-egraph-to-cps-megakernel eg root 16 2 16 #f #f 1 4 500) admitted?))
      (cf-assert-false! "cps-vsync-exceeded" (.@ (compile-egraph-to-cps-megakernel eg root 16 2 16 #f #t 1 4 1501) admitted?))
      (cf-assert-false! "cps-neg-slice" (.@ (compile-egraph-to-cps-megakernel eg root 16 2 16 #f #t 1 4 -1) admitted?))
      (cf-assert-false! "cps-zero-deps" (.@ (compile-egraph-to-cps-megakernel eg root 16 2 16 #f #t 1 0 500) admitted?))
      (cf-assert-false! "cps-neg-epoch" (.@ (compile-egraph-to-cps-megakernel eg root 16 2 16 #f #t -1 4 500) admitted?))
      (cf-assert-false! "cps-zero-cores" (.@ (compile-egraph-to-cps-megakernel eg root 0 2 1 #f #t 1 4 500) admitted?))
      (cf-assert-false! "cps-sram-exceeded" (.@ (compile-egraph-to-cps-megakernel eg root 16 2 16 #f #t 1 4 500 2048) admitted?))
      ;; Ticketed ring handoff checks
      (cf-assert-true! "ring-ok" (verify-agx-ticketed-ring-handoff 2 4 2 4 #t))
      (cf-assert-false! "ring-no-fence" (verify-agx-ticketed-ring-handoff 2 4 2 4 #f))
      (cf-assert-false! "ring-epoch-mismatch" (verify-agx-ticketed-ring-handoff 2 4 1 4 #t))
      (cf-assert-false! "ring-zero-deps" (verify-agx-ticketed-ring-handoff 2 0 2 0 #t))
      (cf-assert-false! "ring-neg-epoch" (verify-agx-ticketed-ring-handoff -1 4 -1 4 #t))
      (cf-assert-false! "ring-nonbool-fence" (verify-agx-ticketed-ring-handoff 2 4 2 4 'yes)))

    ;; 4. Phase-split MIMO wave & epistemic trace cartridge gates
    (cf-assert-true! "mimo-dense-ok" (.@ (schedule-phase-split-mimo-wave 'dense-projection 2 2 1 3 0 #b11 #b11) admitted?))
    (cf-assert-false! "mimo-bogus-phase" (.@ (schedule-phase-split-mimo-wave 'bogus-phase 2 0 0 3 0 #b11 #b01) admitted?))
    (cf-assert-false! "mimo-neg-row-bypass" (.@ (schedule-phase-split-mimo-wave 'dense-projection 12 -10 0 0 0 0 0) admitted?))
    (cf-assert-false! "mimo-alien-kv" (.@ (schedule-phase-split-mimo-wave 'dense-projection 2 0 0 0 1 0 0) admitted?))
    (cf-assert-false! "mimo-attn-alien-dense" (.@ (schedule-phase-split-mimo-wave 'attention-or-gdn 2 0 0 1 0 0 0) admitted?))
    (cf-assert-false! "mimo-off-spine-moe" (.@ (schedule-phase-split-mimo-wave 'routed-moe 2 0 0 0 0 #b101 #b001) admitted?))
    (cf-assert-false! "mimo-scrub-overflow" (.@ (schedule-phase-split-mimo-wave 'dense-projection 2 0 2 0 0 0 0) admitted?))
    (cf-assert-true! "cart-ok" (.@ (admit-epistemic-trace-cartridge 256 0 8 #t) admitted?))
    (cf-assert-false! "cart-oversize" (.@ (admit-epistemic-trace-cartridge 257 0 8 #t) admitted?))
    (cf-assert-false! "cart-leak" (.@ (admit-epistemic-trace-cartridge 128 1 8 #t) admitted?))
    (cf-assert-false! "cart-neg-leak" (.@ (admit-epistemic-trace-cartridge 128 -1 8 #t) admitted?))
    (cf-assert-false! "cart-low-k" (.@ (admit-epistemic-trace-cartridge 128 0 7 #t) admitted?))
    (cf-assert-false! "cart-unverified" (.@ (admit-epistemic-trace-cartridge 128 0 8 #f) admitted?))
    (cf-assert-false! "cart-nonbool-verified" (.@ (admit-epistemic-trace-cartridge 128 0 8 'yes) admitted?)))

  worker-setup:
  (lambda () #t)

  worker-step!:
  (lambda (_ctx w i)
    (let-values (((eg root) (%make-sample-egraph)))
      (let* ((m   (egraph-saturate-ordered-zero-ulp! eg))
             (cps (compile-egraph-to-cps-megakernel eg root 16 2 (fx+ 1 (fxmodulo (fx+ w i) 32)) #f #t i 4 800))
             (mw  (schedule-phase-split-mimo-wave (%phase-sym (fx+ 1 (fxmodulo w 3))) 2 2 1 0 0 #b011 #b111))
             (ct  (admit-epistemic-trace-cartridge 192 0 12 #t)))
        (cf-assert-true! "conc-sat" (fx> m 0))
        (cf-assert-true! "conc-cps" (.@ cps admitted?))
        (cf-assert-true! "conc-mimo" (.@ mw admitted?))
        (cf-assert-true! "conc-cart" (.@ ct admitted?)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((ph  (cf-jint (cf-jref final-st "phaseCode")))
          (tgs (cf-jint (cf-jref final-st "launchedTgs")))
          (cb  (cf-jint (cf-jref final-st "cartridgeBytes")))
          (us  (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx> ph 3) (fx> tgs 32) (fx> cb 256))
        (cf-assert-false! "attack-bogus-phase"
          (.@ (schedule-phase-split-mimo-wave 'unknown-phase 12 -10 0 2 0 #b111 #b001) admitted?))
        (cf-assert-false! "attack-oversub-cps"
          (let-values (((eg root) (%make-sample-egraph)))
            (.@ (compile-egraph-to-cps-megakernel eg root 16 2 tgs #f #f 0 4 2500) admitted?)))
        (cf-assert-false! "attack-oversize-cartridge"
          (.@ (admit-epistemic-trace-cartridge cb -1 2 'yes) admitted?))))))

(def (main . args)
  (conformance-funflow-main! OrderedEgraphCpsMimoSpec. args))
