;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/oopp-prefill/objects.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ .call .cc)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/oopp-prefill/objects)

(include "conformance-funflow-runner.ss")

(.def (RuntimeOoppPrefillObjectsSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-oopp-prefill-objects-safety"
  source-path:          "runtime/oopp-prefill/objects.ss"
  boundary-probe-id:    "runtime-oopp-prefill-objects-safety:bounds"
  concurrency-probe-id: "runtime-oopp-prefill-objects-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed state & constants
    (cf-assert-true!  "sealed"    (oopp-prefill-objects-sealed?))
    (cf-assert-eq!    "ver"       +oopp-prefill-contract-version+ 1)
    (cf-assert-eq!    "max-l"     +oopp-prefill-max-layers+ 64)
    (cf-assert-eq!    "def-chk"   +oopp-prefill-default-chunk-tokens+ 32)

    ;; 2. Hybrid mask disjointness & bounds
    (cf-assert-true!  "msk-ok"    (oopp-hybrid-masks-valid? 8 #b01010101 #b10101010))
    (cf-assert-true!  "msk-64"    (oopp-hybrid-masks-valid? 64 (arithmetic-shift 1 63) 1))
    (cf-assert-false! "msk-ovlp"  (oopp-hybrid-masks-valid? 8 #b011 #b010))
    (cf-assert-false! "msk-oob"   (oopp-hybrid-masks-valid? 4 #b10000 0))
    (cf-assert-false! "msk-neg1"  (oopp-hybrid-masks-valid? 8 -1 0))
    (cf-assert-false! "msk-neg2"  (oopp-hybrid-masks-valid? 8 0 -2))
    (cf-assert-false! "msk-l0"    (oopp-hybrid-masks-valid? 0 0 0))
    (cf-assert-false! "msk-l65"   (oopp-hybrid-masks-valid? 65 0 0))

    ;; 3. Scheduler, chunk planning, slicing & O(N log N) priority merge-sort
    (let* ((sched (make-oopp-prefill-scheduler "sched-a" 16 5000))
           (c1    (plan-oopp-chunk 1 'oopp-prefill 10 32 16 16 16 5000 #f))
           (c2    (plan-oopp-chunk 2 'decode 20 0 16 16 16 5000 #f))
           (c3    (plan-oopp-chunk 3 'speculative-verify 10 0 16 16 0 2500 #t))
           (s1    (plan-oopp-hybrid-schedule sched 8 #b0101 #b1010))
           (sl    (slice-prompt-into-oopp-chunks sched 10 40 5))
           (ord   (sort-oopp-waves-out-of-order (list c1 c2 c3))))
      (cf-assert-eq!   "lk-cnt"   (oopp-layer-kind-count sched) 2)
      (cf-assert-true! "v-c1"     (verify-oopp-prefill-plan! c1))
      (cf-assert-true! "v-s1"     (verify-oopp-prefill-plan! s1))
      (cf-assert-eq!   "sl-len"   (length sl) 3)
      (cf-assert-eq!   "sl-last"  (oopp-chunk-plan-chunk-tokens (caddr sl)) 8)
      (cf-assert-eq!   "ord-0"    (oopp-chunk-plan-wave-id (car ord)) 2)
      (cf-assert-eq!   "ord-1"    (oopp-chunk-plan-wave-id (cadr ord)) 3)
      (cf-assert-eq!   "ord-2"    (oopp-chunk-plan-wave-id (caddr ord)) 1)
      (cf-assert-true! "bad-sl-w" (cf-rejects-error? (lambda () (slice-prompt-into-oopp-chunks sched -1 32 0))))
      (cf-assert-true! "bad-sl-t" (cf-rejects-error? (lambda () (slice-prompt-into-oopp-chunks sched 0 -4 0)))))
    (cf-assert-true! "bad-wid"    (cf-rejects-error? (lambda () (plan-oopp-chunk -1 'oopp-prefill 0 0 8 8 8 5000 #f))))
    (cf-assert-true! "bad-ph"     (cf-rejects-error? (lambda () (plan-oopp-chunk 0 'bogus 0 0 8 8 8 5000 #f))))
    (cf-assert-true! "bad-ro"     (cf-rejects-error? (lambda () (plan-oopp-chunk 0 'decode 0 0 8 8 1 5000 #t))))
    (cf-assert-true! "bad-ret"    (cf-rejects-error? (lambda () (plan-oopp-chunk 0 'decode 0 0 8 8 8 2499 #f))))
    (cf-assert-true! "bad-sched"  (cf-rejects-error? (lambda () (make-oopp-prefill-scheduler "x" 0 5000))))
    (cf-assert-true! "bad-v"      (cf-rejects-error? (lambda () (verify-oopp-prefill-plan! 'bogus))))

    ;; 4. Pyramid curve & ExFold GPU/centroid admission (non-negative loss & fanin)
    (let* ((pyr (plan-oopp-pyramid-curve 8 64 4 4 8 #b11111110 '((0 . 10000) (4 . 5000))))
           (ex0 (plan-oopp-exfold-policy 0 4))
           (ex1 (plan-oopp-exfold-policy 500 4)))
      (cf-assert-true!  "v-pyr"   (verify-oopp-prefill-plan! pyr))
      (cf-assert-true!  "eff-ok"  (and (fx>= (oopp-pyramid-plan-effective-compute-bps pyr) 2500)
                                       (fx<= (oopp-pyramid-plan-effective-compute-bps pyr) 10000)))
      (cf-assert-false! "ex0-no"  (.call OoppExFoldGpuPolicy. .admit? ex0 #f #f #t 100 0))
      (cf-assert-true!  "ex1-ok"  (.call OoppExFoldGpuPolicy. .admit? ex1 #f #f #t 100 0))
      (cf-assert-false! "ex1-neg" (.call OoppExFoldGpuPolicy. .admit? ex1 #f #f #t -1 0))
      (cf-assert-false! "ex1-fn"  (.call OoppExFoldGpuPolicy. .admit? ex1 #f #f #t 100 -1))
      (cf-assert-false! "ex1-pr"  (.call OoppExFoldGpuPolicy. .admit? ex1 #t #f #t 100 0))
      (cf-assert-false! "ex1-hi"  (.call OoppExFoldGpuPolicy. .admit? ex1 #f #f #t 500 0)))
    (cf-assert-true!  "exb-ok"    (oopp-exfold-admit-bounds-valid? 500 4 100 2))
    (cf-assert-false! "exb-neg"   (oopp-exfold-admit-bounds-valid? 500 4 -1 2))
    (cf-assert-false! "exb-fn"    (oopp-exfold-admit-bounds-valid? 500 4 100 -1))
    (cf-assert-false! "exb-t0"    (oopp-exfold-admit-bounds-valid? 0 4 0 0))
    (cf-assert-true!  "pyr-neg"   (cf-rejects-error? (lambda () (plan-oopp-pyramid-curve 4 32 -1 2 4 #b1110 '()))))
    (cf-assert-true!  "ex-bad"    (cf-rejects-error? (lambda () (plan-oopp-exfold-policy -1 4))))

    ;; 5. Bypass, octant, centroid, SLC, lease, pingpong, context regime & megawave
    (cf-assert-eq!    "oct-0"     (.call OoppEpistemicBypassPolicy. .surprisal-octant 0) 0)
    (cf-assert-eq!    "oct-neg"   (.call OoppEpistemicBypassPolicy. .surprisal-octant -50) 0)
    (cf-assert-eq!    "oct-1"     (.call OoppEpistemicBypassPolicy. .surprisal-octant 1250) 1)
    (cf-assert-eq!    "oct-8"     (.call OoppEpistemicBypassPolicy. .surprisal-octant 12000) 8)
    (cf-assert-eq!    "byp-0"     (select-epistemic-bypass-k #f 500) 0)
    (cf-assert-eq!    "byp-neg"   (select-epistemic-bypass-k #f -1) 2)
    (cf-assert-eq!    "byp-prot"  (select-epistemic-bypass-k #t 500) 2)
    (cf-assert-eq!    "surv-0"    (compute-adaptive-survival-bps 0) 2500)
    (cf-assert-eq!    "surv-hi"   (compute-adaptive-survival-bps 10000) 10000)
    (cf-assert-true!  "cen-ok"    (.call OnlineExFoldCentroidPolicy. .admit-fold? OnlineExFoldCentroidPolicy. 1 2 8 9000 #t 0))
    (cf-assert-false! "cen-negf"  (.call OnlineExFoldCentroidPolicy. .admit-fold? OnlineExFoldCentroidPolicy. 1 2 8 9000 #t -1))
    (cf-assert-eq!    "slc-pin"   (.call SlcHotExpertAffinityPolicy. .max-pinned-experts SlcHotExpertAffinityPolicy.) 12)
    (cf-assert-true!  "slc-ok"    (.call SlcHotExpertAffinityPolicy. .budget-ok? SlcHotExpertAffinityPolicy. 12))
    (let ((ls (settle-oopp-stream-lease 8 12 #t))
          (pp (plan-oopp-hetero-pingpong 64 4 2 3))
          (rg (plan-zero-penalty-context-regime 16 1000 16384 'normal 120000))
          (mw (plan-megawave-slc-dispatch 4096 4 64 1024 2048 16384 'normal 1))
          (mw1 (plan-megawave-slc-dispatch 512 4 64 1024 2048 16384 'normal 0)))
      (cf-assert-eq!    "ls-bill"   (oopp-stream-lease-billed-slices ls) 8)
      (cf-assert-eq!    "pp-gpu"    (.@ pp gpu-slot) 1)
      (cf-assert-eq!    "pp-cpu"    (.@ pp cpu-slot) 0)
      (cf-assert-true!  "rg-s"      (fx>= (.@ rg survival-bps) 2500))
      (cf-assert-true!  "mw-wf"     (fx>= (.@ mw waves-fused) 2))
      (cf-assert-true!  "mw-promo"  (.@ mw multitile-promoted?))
      (cf-assert-false! "mw1-nop"   (.@ mw1 multitile-promoted?)))
    (cf-assert-true! "ls-bad"     (cf-rejects-error? (lambda () (settle-oopp-stream-lease 0 1 #f))))
    (cf-assert-true! "pp-neg-we"  (cf-rejects-error? (lambda () (plan-oopp-hetero-pingpong 64 4 2 -1))))
    (cf-assert-true! "rg-neg-s"   (cf-rejects-error? (lambda () (plan-zero-penalty-context-regime 16 -1 8192 'normal 1000))))
    (cf-assert-true! "mw-bad-h"   (cf-rejects-error? (lambda () (plan-megawave-slc-dispatch 1024 4 16 0 4096 8192 'normal 0)))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let* ((p1  (plan-oopp-chunk wid 'oopp-prefill (fxmodulo iter 5) 64 16 16 16 5000 #f))
           (p2  (plan-oopp-chunk (fx+ wid 10) 'decode (fx+ 5 (fxmodulo iter 5)) 0 16 16 16 5000 #f))
           (ord (sort-oopp-waves-out-of-order (list p1 p2))))
      (cf-assert-true!  "p8-sealed" (oopp-prefill-objects-sealed?))
      (cf-assert-true!  "p8-mask"   (oopp-hybrid-masks-valid? 16 #x00ff #xff00))
      (cf-assert-false! "p8-negm"   (oopp-hybrid-masks-valid? 16 -1 0))
      (cf-assert-eq!    "p8-ord"    (oopp-chunk-plan-wave-id (car ord)) (fx+ wid 10))
      (cf-assert-eq!    "p8-byp"    (select-epistemic-bypass-k #f -5) 2)))

  check-state!:
  (lambda (st tag)
    (let ((ml    (cf-state-int  st "maxLayersCount"))
          (bad?  (cf-state-bool st "badMaskOrNegLossAdmitted"))
          (seal? (cf-state-bool st "ooppPrefillSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":max-layers") ml 64)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (oopp-prefill-objects-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! RuntimeOoppPrefillObjectsSafetySpec. args))
