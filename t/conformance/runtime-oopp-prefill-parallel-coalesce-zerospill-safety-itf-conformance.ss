;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/oopp-prefill/parallel-coalesce-zerospill.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .call object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/oopp-prefill/parallel-coalesce-zerospill)

(include "conformance-funflow-runner.ss")

(def (%assert-throws! label thunk)
  (let ((threw? #f))
    (with-catch (lambda (_e) (set! threw? #t)) thunk)
    (cf-assert-true! label threw?)))

(.def (RuntimeOoppPrefillParallelCoalesceZerospillSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-oopp-prefill-parallel-coalesce-zerospill-safety"
  source-path:          "runtime/oopp-prefill/parallel-coalesce-zerospill.ss"
  boundary-probe-id:    "runtime-oopp-prefill-parallel-coalesce-zerospill-safety:bounds"
  concurrency-probe-id: "runtime-oopp-prefill-parallel-coalesce-zerospill-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO contract sealing
    (cf-assert-true! "sealed"   (parallel-coalesce-zerospill-sealed?))
    (cf-assert-true! "contract" (object? ParallelCoalesceZerospillContract.))
    (cf-assert-eq!   "tg-256"   (.@ ParallelCoalesceZerospillContract. tg-threads) 256)
    (cf-assert-eq!   "ka-64"    (.@ ParallelCoalesceZerospillContract. paired-k-align) 64)
    (cf-assert-eq!   "sram-16k" (.@ ParallelCoalesceZerospillContract. half-core-sram-cap) 16384)
    (cf-assert-eq!   "oopp-flr" (.@ ParallelCoalesceZerospillContract. oopp-hard-floor-bps) 2500)

    ;; 2. ParallelCoalescerPolicy DAG, bitwise grid rounding, and bypass gate
    (cf-assert-true! "dag-ok" (.call ParallelCoalescerPolicy. .dag-sound? ParallelCoalescerPolicy.))
    (let ((bad-dag (.o (:: @ ParallelCoalescerPolicy.) phase-topk-hist: 2 phase-exfold-emit: 1))
          (alt-tg  (.o (:: @ ParallelCoalescerPolicy.) tg-threads: 100)))
      (cf-assert-false! "dag-bad" (.call ParallelCoalescerPolicy. .dag-sound? bad-dag))
      (cf-assert-eq!    "alt-tg"  (.call ParallelCoalescerPolicy. .topk-grid-tgs alt-tg 250) 3))
    (cf-assert-eq! "topk-0"   (.call ParallelCoalescerPolicy. .topk-grid-tgs ParallelCoalescerPolicy. 0) 0)
    (cf-assert-eq! "topk-1"   (.call ParallelCoalescerPolicy. .topk-grid-tgs ParallelCoalescerPolicy. 1) 1)
    (cf-assert-eq! "topk-256" (.call ParallelCoalescerPolicy. .topk-grid-tgs ParallelCoalescerPolicy. 256) 1)
    (cf-assert-eq! "topk-257" (.call ParallelCoalescerPolicy. .topk-grid-tgs ParallelCoalescerPolicy. 257) 2)
    (cf-assert-eq! "scat-0"   (.call ParallelCoalescerPolicy. .scatter-grid-tgs ParallelCoalescerPolicy. 0 8) 0)
    (cf-assert-eq! "scat-k0"  (.call ParallelCoalescerPolicy. .scatter-grid-tgs ParallelCoalescerPolicy. 16 0) 0)
    (cf-assert-eq! "scat-2"   (.call ParallelCoalescerPolicy. .scatter-grid-tgs ParallelCoalescerPolicy. 64 8) 2)
    (cf-assert-true!  "byp-ok"   (.call ParallelCoalescerPolicy. .bypass-admitted? #f 2000 1999))
    (cf-assert-false! "byp-eq"   (.call ParallelCoalescerPolicy. .bypass-admitted? #f 2000 2000))
    (cf-assert-false! "byp-spn"  (.call ParallelCoalescerPolicy. .bypass-admitted? #t 2000 100))
    (cf-assert-false! "byp-t0"   (.call ParallelCoalescerPolicy. .bypass-admitted? #f 0 0))
    (cf-assert-false! "byp-thi"  (.call ParallelCoalescerPolicy. .bypass-admitted? #f 10001 100))
    (cf-assert-false! "byp-neg"  (.call ParallelCoalescerPolicy. .bypass-admitted? #f 2000 -1))

    ;; 3. ZeroSpillPairedTilePolicy alignment (pow2 bitmask & generic fallback)
    (cf-assert-true!  "zs-ok"   (.call ZeroSpillPairedTilePolicy. .admit-zerospill? ZeroSpillPairedTilePolicy. 4096 12288 8 1024))
    (cf-assert-false! "zs-hna"  (.call ZeroSpillPairedTilePolicy. .admit-zerospill? ZeroSpillPairedTilePolicy. 4090 12288 8 1024))
    (cf-assert-false! "zs-fna"  (.call ZeroSpillPairedTilePolicy. .admit-zerospill? ZeroSpillPairedTilePolicy. 4096 12280 8 1024))
    (cf-assert-false! "zs-b0"   (.call ZeroSpillPairedTilePolicy. .admit-zerospill? ZeroSpillPairedTilePolicy. 4096 12288 0 1024))
    (cf-assert-false! "zs-occ"  (.call ZeroSpillPairedTilePolicy. .admit-zerospill? ZeroSpillPairedTilePolicy. 4096 12288 8 512))
    (let ((alt-ka (.o (:: @ ZeroSpillPairedTilePolicy.) paired-k-align: 48)))
      (cf-assert-true!  "zs-48ok" (.call ZeroSpillPairedTilePolicy. .admit-zerospill? alt-ka 96 144 4 1024))
      (cf-assert-false! "zs-48no" (.call ZeroSpillPairedTilePolicy. .admit-zerospill? alt-ka 95 144 4 1024)))

    ;; 4. ContextCeilingGovernorPolicy tier selection + fail-closed throws
    (let ((c-lp (.call ContextCeilingGovernorPolicy. .select-tier ContextCeilingGovernorPolicy.
                       16384 5000 5000 100 64 1000 8192 4096 0))
          (c-pc (.call ContextCeilingGovernorPolicy. .select-tier ContextCeilingGovernorPolicy.
                       16384 5000 5000 600 64 1000 8192 4096 0))
          (c-gp (.call ContextCeilingGovernorPolicy. .select-tier ContextCeilingGovernorPolicy.
                       16384 5000 5000 900 64 1000 8192 4096 0))
          (c-os (.call ContextCeilingGovernorPolicy. .select-tier ContextCeilingGovernorPolicy.
                       16384 5000 5000 100 64 1000 8192 4096 2)))
      ;; eff-kv = 16384 * 0.5 * 0.5 = 4096; attn-us = (4096 * 64) >> 10 = 256
      (cf-assert-eq!    "c-lp-kv"  (.@ c-lp eff-kv-tokens) 4096)
      (cf-assert-eq!    "c-lp-us"  (.@ c-lp stage0-est-us) 356)
      (cf-assert-eq!    "c-lp-t"   (.@ c-lp execution-tier) 'low-power-cpu)
      (cf-assert-true!  "c-lp-zp"  (.@ c-lp zero-penalty?))
      (cf-assert-eq!    "c-pc-us"  (.@ c-pc stage0-est-us) 856)
      (cf-assert-eq!    "c-pc-t"   (.@ c-pc execution-tier) 'perf-cpu)
      (cf-assert-true!  "c-pc-zp"  (.@ c-pc zero-penalty?))
      (cf-assert-eq!    "c-gp-t"   (.@ c-gp execution-tier) 'gpu-attn-offload)
      (cf-assert-false! "c-gp-zp"  (.@ c-gp zero-penalty?))
      (cf-assert-eq!    "c-os-t"   (.@ c-os execution-tier) 'gpu-attn-offload))

    (%assert-throws! "bad-ctx0"  (lambda () (.call ContextCeilingGovernorPolicy. .select-tier ContextCeilingGovernorPolicy. 0 5000 5000 100 64 1000 8192 4096 0)))
    (%assert-throws! "bad-oopp"  (lambda () (.call ContextCeilingGovernorPolicy. .select-tier ContextCeilingGovernorPolicy. 8192 2499 5000 100 64 1000 8192 4096 0)))
    (%assert-throws! "bad-head"  (lambda () (.call ContextCeilingGovernorPolicy. .select-tier ContextCeilingGovernorPolicy. 8192 5000 5000 100 64 1000 2048 4096 0)))
    (%assert-throws! "bad-gdn"   (lambda () (.call ContextCeilingGovernorPolicy. .select-tier ContextCeilingGovernorPolicy. 8192 5000 5000 -1 64 1000 8192 4096 0)))
    (%assert-throws! "bad-osp"   (lambda () (.call ContextCeilingGovernorPolicy. .select-tier ContextCeilingGovernorPolicy. 8192 5000 5000 100 64 1000 8192 4096 -1)))

    ;; 5. End-to-end planner & admissibility gate
    (let ((p-ok (plan-parallel-coalesce-zerospill 64 8 4096 12288 1024 16384 5000 5000 100 64 1000 8192 4096 0))
          (p-fb (plan-parallel-coalesce-zerospill 64 8 4090 12288 1024 16384 5000 5000 100 64 1000 8192 4096 0)))
      (cf-assert-eq!    "p-ok-t"   (.@ p-ok parallel-coalesce-topk-tgs) 1)
      (cf-assert-eq!    "p-ok-s"   (.@ p-ok parallel-coalesce-scatter-tgs) 2)
      (cf-assert-true!  "p-ok-zs"  (.@ p-ok zerospill-paired-admitted?))
      (cf-assert-eq!    "p-ok-cap" (.@ p-ok effective-tile-cap) 64)
      (cf-assert-false! "p-fb-zs"  (.@ p-fb zerospill-paired-admitted?))
      (cf-assert-eq!    "p-fb-cap" (.@ p-fb effective-tile-cap) 128))
    (cf-assert-true!  "adm-ok"  (parallel-coalesce-zerospill-admissible? 64 8 4096 12288 1024 16384 5000 5000 100 64 1000 8192 4096 0))
    (cf-assert-false! "adm-bad" (parallel-coalesce-zerospill-admissible? 64 8 4090 12288 1024 16384 2400 5000 100 64 1000 8192 4096 0)))

  worker-step!:
  (lambda (_ctx wid _iter)
    (cf-assert-true! "p8-seal" (parallel-coalesce-zerospill-sealed?))
    (let ((p (plan-parallel-coalesce-zerospill (fx* (fx+ wid 1) 16) 8 4096 12288 1024 16384 5000 5000 100 64 1000 8192 4096 0)))
      (cf-assert-true! "p8-zs" (.@ p zerospill-paired-admitted?))
      (cf-assert-eq!   "p8-cap" (.@ p effective-tile-cap) 64)))

  check-state!:
  (lambda (st tag)
    (let ((plans  (cf-st-get st "plansAdmitted" -1))
          (kmod   (cf-st-get st "kAlignMod64" 1))
          (sram   (cf-st-get st "tileSramBytes" 99999))
          (oopp   (cf-st-get st "ooppKeepBps" 0))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-true! (string-append tag ":plans")  (and (fx>= plans 0) (fx<= plans 5)))
      (cf-assert-true! (string-append tag ":sram")   (fx<= sram 16384))
      (cf-assert-true! (string-append tag ":sealed") (and sealed (parallel-coalesce-zerospill-sealed?)))
      (cf-assert-true! (string-append tag ":adm")
        (parallel-coalesce-zerospill-admissible? 64 8 (fx+ 4096 kmod) 12288 1024 16384 oopp 5000 100 64 1000 8192 4096 0))
      (cf-assert-false! (string-append tag ":unsafe") unsafe))))

(def (main . args)
  (conformance-funflow-main! RuntimeOoppPrefillParallelCoalesceZerospillSafetySpec. args))
