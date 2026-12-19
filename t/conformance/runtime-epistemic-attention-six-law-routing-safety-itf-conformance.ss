;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/epistemic-attention/six-law-routing.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing)

(include "conformance-funflow-runner.ss")

(.def (RuntimeEpistemicAttentionSixLawRoutingSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-epistemic-attention-six-law-routing-safety"
  source-path:          "runtime/epistemic-attention/six-law-routing.ss"
  boundary-probe-id:    "runtime-epistemic-attention-six-law-routing-safety:bounds"
  concurrency-probe-id: "runtime-epistemic-attention-six-law-routing-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & track separation predicates
    (cf-assert-true!  "sealed"    (six-law-routing-sealed?))
    (cf-assert-true!  "pol-obj"   (object? SixLawAttentionPolicy.))
    (cf-assert-true!  "strict-t"  (six-law-strict-track? +six-law-track-flat-strict-zero-ulp+))
    (cf-assert-false! "strict-r"  (six-law-strict-track? +six-law-track-star-causal-routed-top-m+))
    (cf-assert-false! "split-f"   (six-law-head-role-split-allowed? +six-law-track-flat-strict-zero-ulp+))
    (cf-assert-true!  "split-t"   (six-law-head-role-split-allowed? +six-law-track-star-causal-routed-top-m+))
    (cf-assert-true!  "flag-s"    (six-law-strict-zero-ulp-flag? +six-law-track-flat-strict-zero-ulp+))

    ;; 2. Block bounds check
    (cf-assert-true!  "inb-empty" (six-law-all-blocks-in-bounds? 4 '()))
    (cf-assert-true!  "inb-ok"    (six-law-all-blocks-in-bounds? 4 '(0 3)))
    (cf-assert-false! "inb-neg"   (six-law-all-blocks-in-bounds? 4 '(-1 2)))
    (cf-assert-false! "inb-hi"    (six-law-all-blocks-in-bounds? 4 '(0 4)))
    (cf-assert-false! "inb-nneg"  (six-law-all-blocks-in-bounds? -1 '()))

    ;; 3. Routed blocklist admission: valid + every fail-closed gate
    (let ((tr +six-law-track-star-causal-routed-top-m+)
          (ts +six-law-track-flat-strict-zero-ulp+))
      (cf-assert-true!  "admit-ok"   (six-law-routed-blocklist-admit? tr 0 1 0 7 7 2 2 8 '(0 1) 1024 512))
      (cf-assert-false! "rej-strict" (six-law-routed-blocklist-admit? ts 0 1 0 7 7 2 2 8 '(0 1) 1024 512))
      (cf-assert-false! "rej-swa"    (six-law-routed-blocklist-admit? tr 128 1 0 7 7 2 2 8 '(0 1) 1024 512))
      (cf-assert-false! "rej-batch"  (six-law-routed-blocklist-admit? tr 0 2 0 7 7 2 2 8 '(0 1) 1024 512))
      (cf-assert-false! "rej-tree"   (six-law-routed-blocklist-admit? tr 0 1 1 7 7 2 2 8 '(0 1) 1024 512))
      (cf-assert-false! "rej-wep"    (six-law-routed-blocklist-admit? tr 0 1 0 7 6 2 2 8 '(0 1) 1024 512))
      (cf-assert-false! "rej-cep"    (six-law-routed-blocklist-admit? tr 0 1 0 7 7 2 1 8 '(0 1) 1024 512))
      (cf-assert-false! "rej-nb0"    (six-law-routed-blocklist-admit? tr 0 1 0 7 7 2 2 0 '(0) 1024 0))
      (cf-assert-false! "rej-empty"  (six-law-routed-blocklist-admit? tr 0 1 0 7 7 2 2 8 '() 1024 0))
      (cf-assert-false! "rej-oob"    (six-law-routed-blocklist-admit? tr 0 1 0 7 7 2 2 8 '(0 8) 1024 512))
      (cf-assert-false! "rej-bpb0"   (six-law-routed-blocklist-admit? tr 0 1 0 7 7 2 2 8 '(0 1) 0 0))
      (cf-assert-false! "rej-obsneg" (six-law-routed-blocklist-admit? tr 0 1 0 7 7 2 2 8 '(0 1) 1024 -1))
      ;; Maxwell observer cost >= saved-kv-bytes (`(8-2)*1024 = 6144`) must fail closed
      (cf-assert-false! "rej-mx-eq"  (six-law-routed-blocklist-admit? tr 0 1 0 7 7 2 2 8 '(0 1) 1024 6144))
      (cf-assert-false! "rej-mx-gt"  (six-law-routed-blocklist-admit? tr 0 1 0 7 7 2 2 8 '(0 1) 1024 7000))

      ;; 4. Exact BPAT bytes calculation
      (cf-assert-eq! "bpat-routed" (six-law-layer-kv-bpat-bytes #t 8 2 1024 512) 2560)
      (cf-assert-eq! "bpat-full"   (six-law-layer-kv-bpat-bytes #f 8 2 1024 512) 8192)

      ;; 5. Full dispatch plan covering every reason branch
      (let ((p-ok  (six-law-plan-attention-dispatch tr 32 8 0 1 0 5 5 3 3 8 '(0 2) 1024 512))
            (p-st  (six-law-plan-attention-dispatch ts 32 8 0 1 0 5 5 3 3 8 '(0 2) 1024 512))
            (p-swa (six-law-plan-attention-dispatch tr 32 8 64 1 0 5 5 3 3 8 '(0 2) 1024 512))
            (p-b2  (six-law-plan-attention-dispatch tr 32 8 0 2 0 5 5 3 3 8 '(0 2) 1024 512))
            (p-ep  (six-law-plan-attention-dispatch tr 32 8 0 1 0 5 4 3 3 8 '(0 2) 1024 512))
            (p-oob (six-law-plan-attention-dispatch tr 32 8 0 1 0 5 5 3 3 8 '(0 9) 1024 512))
            (p-mx  (six-law-plan-attention-dispatch tr 32 8 0 1 0 5 5 3 3 8 '(0 2) 1024 6144)))
        (cf-assert-true!  "p-ok-a"   (six-law-attention-dispatch-plan-routed-admitted? p-ok))
        (cf-assert-eq!    "p-ok-r"   (six-law-attention-dispatch-plan-reason p-ok) 'routed-super32-admitted)
        (cf-assert-eq!    "p-ok-eff" (six-law-attention-dispatch-plan-effective-bpat-bytes p-ok) 2560)
        (cf-assert-true!  "p-ok-rat" (> (six-law-attention-dispatch-plan-bpat-reduction-ratio p-ok) 3.0))
        (cf-assert-false! "p-st-a"   (six-law-attention-dispatch-plan-routed-admitted? p-st))
        (cf-assert-eq!    "p-st-r"   (six-law-attention-dispatch-plan-reason p-st) 'flat-strict-zero-ulp-locked)
        (cf-assert-eq!    "p-swa-r"  (six-law-attention-dispatch-plan-reason p-swa) 'swa-layer-excluded)
        (cf-assert-eq!    "p-b2-r"   (six-law-attention-dispatch-plan-reason p-b2) 'non-b1-or-tree-fallback)
        (cf-assert-eq!    "p-ep-r"   (six-law-attention-dispatch-plan-reason p-ep) 'stale-route-epoch)
        (cf-assert-eq!    "p-oob-r"  (six-law-attention-dispatch-plan-reason p-oob) 'invalid-or-oob-blocklist)
        (cf-assert-eq!    "p-mx-r"   (six-law-attention-dispatch-plan-reason p-mx) 'maxwell-observer-cost-exceeds-savings))))

  worker-step!:
  (lambda (_ctx wid _iter)
    (cf-assert-true! "p8-seal" (six-law-routing-sealed?))
    (let ((p (six-law-plan-attention-dispatch
               +six-law-track-star-causal-routed-top-m+
               32 8 0 1 0 wid wid 1 1 8 '(0 1) 1024 256)))
      (cf-assert-true! "p8-admit" (six-law-attention-dispatch-plan-routed-admitted? p))))

  check-state!:
  (lambda (st tag)
    (let ((rd     (cf-st-get st "routedDispatches" -1))
          (sv     (cf-st-get st "strictLockViolations" 1))
          (oob    (cf-st-get st "oobBlockHits" 1))
          (mxd    (cf-st-get st "maxwellDeficitHits" 1))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-true!  (string-append tag ":rd")     (and (fixnum? rd) (fx>= rd 0) (fx<= rd 5)))
      (cf-assert-eq!    (string-append tag ":strict") sv 0)
      (cf-assert-eq!    (string-append tag ":oob")    oob 0)
      (cf-assert-eq!    (string-append tag ":mxd")    mxd 0)
      (cf-assert-true!  (string-append tag ":seal")   sealed)
      (cf-assert-false! (string-append tag ":unsafe") unsafe))))

(def (main . args)
  (conformance-funflow-main! RuntimeEpistemicAttentionSixLawRoutingSafetySpec. args))
