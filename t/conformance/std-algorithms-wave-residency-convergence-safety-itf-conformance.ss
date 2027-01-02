;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/algorithms/wave-residency-convergence.ss` (strongly coupled to
;;; `Runtime.config` Dynamic Config live reload, shadow promotion, and O(1) rollback).

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/algorithms/wave-residency-convergence
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/active-snapshot)

(include "conformance-funflow-runner.ss")

(def (%f32-row-mass ws b K)
  (let ((base (fx* b K)))
    (let lp ((k 0) (acc 0.0))
      (if (fx>= k K) acc (lp (fx+ k 1) (fl+ acc (f32vector-ref ws (fx+ base k))))))))

(.def (StdAlgorithmsWaveResidencyConvergenceSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-algorithms-wave-residency-convergence-safety"
  source-path:          "std/algorithms/wave-residency-convergence.ss"
  boundary-probe-id:    "std-algorithms-wave-residency-convergence-safety:bounds"
  concurrency-probe-id: "std-algorithms-wave-residency-convergence-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & parameter bounds validation
    (cf-assert-true!  "sealed"    (wave-residency-convergence-sealed?))
    (cf-assert-true!  "facade"    (object? WaveResidencyConvergenceContract.))
    (cf-assert-eq!    "bkl-q16"   +wrc-bkl-floor-q16+ 39322)
    (cf-assert-true!  "spec-ok"   (wave-residency-convergence-spec-valid? 75 40 6 512 2 76 60 3072 1024))
    (cf-assert-false! "spec-exlo" (wave-residency-convergence-spec-valid? 49 40 6 512 2 76 60 3072 1024))
    (cf-assert-false! "spec-bkh"  (wave-residency-convergence-spec-valid? 75 80 6 512 2 76 60 3072 1024))
    (cf-assert-false! "spec-cu"   (wave-residency-convergence-spec-valid? 75 40 1 512 2 76 60 3072 1024))
    (cf-assert-false! "spec-pf"   (wave-residency-convergence-spec-valid? 75 40 6 32 2 76 60 3072 1024))
    (cf-assert-false! "spec-dl"   (wave-residency-convergence-spec-valid? 75 40 6 512 0 76 60 3072 1024))
    (cf-assert-false! "spec-cln"  (wave-residency-convergence-spec-valid? 75 40 6 512 2 90 60 3072 1024))
    (cf-assert-false! "spec-wrn"  (wave-residency-convergence-spec-valid? 75 40 6 512 2 76 80 3072 1024))
    (cf-assert-false! "spec-os"   (wave-residency-convergence-spec-valid? 75 40 6 512 2 76 60 1024 1024))
    (cf-assert-false! "spec-brk"  (wave-residency-convergence-spec-valid? 75 40 6 512 2 76 60 3072 256))
    (cf-assert-false! "obj-non"   (wave-residency-convergence-spec-object-valid? 'not-obj))
    (cf-assert-false! "obj-bad"   (wave-residency-convergence-spec-object-valid? (.o prefill-cold-union-cap: 1)))

    ;; 2. Strong Dynamic Config binding: live hot-reload, shadow candidate CAS promotion & O(1) rollback
    (let ((rt (make-dynamic-config-runtime)))
      (with-active-serve-dynamic-config rt
        (lambda ()
          (refresh-serve-dynamic-config-cache! rt)
          (let ((p0 (active-serve-headroom-proto)))
            (cf-assert-true! "dc-p0-valid" (wave-residency-convergence-spec-object-valid? p0))
            (cf-assert-true! "dc-p0-b1"    (wave-residency-convergence-b1-admissible-for-config? p0 1 52 128 39322)))
          ;; Live JSON hot-reload raising bkl-single-cb-min-cap-pct to 50 and prefill-cold-union-cap to 12
          (let-values (((ok1 g1 _n1)
                        (dynamic-config-reload-json!
                          rt 'headroom
                          "{\"bkl-single-cb-min-cap-pct\":50,\"prefill-cold-union-cap\":12}"
                          "<conformance-dc-wave>" hot-swap?: #t)))
            (cf-assert-true! "dc-g1-ok"  ok1)
            (cf-assert-true! "dc-g1-pos" (fx> g1 0))
            (refresh-serve-dynamic-config-cache! rt)
            (cf-assert-eq! "dc-g1-bkl" (active-headroom-bkl-single-cb-min-cap-pct) 50)
            (cf-assert-eq! "dc-g1-cu"  (active-headroom-prefill-cold-union-cap) 12)
            (let ((p1 (active-serve-headroom-proto)))
              (cf-assert-false! "dc-p1-52-rej" (wave-residency-convergence-b1-admissible-for-config? p1 1 52 128 39322))
              (cf-assert-true!  "dc-p1-64-ok"  (wave-residency-convergence-b1-admissible-for-config? p1 1 64 128 39322))))
          ;; Shadow evaluation + CAS promotion to 45%
          (let-values (((sh-ok? base-gen shadow)
                        (dynamic-config-eval-shadow-candidate
                          rt 'headroom "{\"bkl-single-cb-min-cap-pct\":45}" #f)))
            (cf-assert-true! "dc-shadow-ok" sh-ok?)
            (let-values (((prom-ok? _pg _pn) (dynamic-config-promote-if-gen! rt 'headroom base-gen shadow)))
              (cf-assert-true! "dc-shadow-prom" prom-ok?))
            (refresh-serve-dynamic-config-cache! rt)
            (cf-assert-eq! "dc-g2-bkl" (active-headroom-bkl-single-cb-min-cap-pct) 45))
          ;; O(1) rollback twice restores baseline
          (let-values (((rb1 _g1 _r1) (dynamic-config-rollback! rt 'headroom))
                       ((rb2 _g2 _r2) (dynamic-config-rollback! rt 'headroom)))
            (cf-assert-true! "dc-rb1" rb1)
            (cf-assert-true! "dc-rb2" rb2))
          (refresh-serve-dynamic-config-cache! rt)
          (let ((p-rb (active-serve-headroom-proto)))
            (cf-assert-true! "dc-rb-52-ok" (wave-residency-convergence-b1-admissible-for-config? p-rb 1 52 128 39322))))))

    ;; 3. Tight-UMA bridge coupling, Single-CB B=1..16 & Mode A admission
    (cf-assert-false! "cpl-tight" (live-slab-bridge-coupling-admissible? 55 128 0 75))
    (cf-assert-true!  "cpl-wide"  (live-slab-bridge-coupling-admissible? 96 128 0 75))
    (cf-assert-true!  "cpl-rank"  (live-slab-bridge-coupling-admissible? 36 128 1 75))
    (cf-assert-true!  "cpl-e0"    (live-slab-bridge-coupling-admissible? 0 0 0 75))
    (cf-assert-false! "scb-b0"    (live-single-cb-b1-cert-admissible? 0 64 128 39322 40 75))
    (cf-assert-false! "scb-b17"   (live-single-cb-b1-cert-admissible? 17 64 128 39322 40 75))
    (cf-assert-true!  "scb-b4"    (live-single-cb-b1-cert-admissible? 4 32 128 65536 40 75))
    (cf-assert-false! "scb-ex"    (live-single-cb-b1-cert-admissible? 1 64 128 65536 40 75))
    (cf-assert-true!  "scb-bkl"   (live-single-cb-b1-cert-admissible? 1 52 128 39322 40 75))
    (cf-assert-true!  "modea-b9"  (live-single-cb-mode-a-cert-admissible? 9 10 128 65536 #t 0 2 40 75))
    (cf-assert-true!  "modea-bkl" (live-single-cb-mode-a-cert-admissible? 1 52 128 39322 #t 1 2 40 75))
    (cf-assert-false! "modea-ex1" (live-single-cb-mode-a-cert-admissible? 1 96 128 65536 #t 1 2 40 75))
    (cf-assert-true!  "modea-ex2" (live-single-cb-mode-a-cert-admissible? 1 96 128 65536 #t 2 2 40 75))

    ;; 4. Pure-GQA anchor split, chunk cap, prefill staging-fit compaction & B=1 resident-first prune
    (cf-assert-false! "gqa-no"  (live-prefill-gqa-anchor-split-needed? #f))
    (cf-assert-true!  "gqa-yes" (live-prefill-gqa-anchor-split-needed? #t))
    (cf-assert-eq!    "chk-nn"  (live-prefill-effective-chunk-cap #t #f 1024 512) 64)
    (cf-assert-eq!    "chk-nom" (live-prefill-effective-chunk-cap #t #t 256 512) 256)
    (cf-assert-eq!    "chk-dns" (live-prefill-effective-chunk-cap #f #t 1024 1024) 512)

    ;; Compaction: ZeroUlpExact fail-closed, truncated vector fail-closed, invalid cfg fail-closed, BKL resident+cold compaction + L1 sum
    (let ((e2s (s32vector 0 1 -1 -1 -1 -1 -1 -1)))
      (let-values (((zw cd rp re ren? pp)
                    (live-prefill-residency-union-compact!
                      2 4 8 (u32vector 0 1 2 3 0 1 4 5)
                      (f32vector 0.4 0.3 0.2 0.1 0.5 0.3 0.1 0.1)
                      e2s 4 2 65536 2 1)))
        (cf-assert-eq! "cmp-0ulp-cd" cd 0) (cf-assert-false! "cmp-0ulp-ren" ren?))
      (let-values (((zw cd rp re ren? pp)
                    (live-prefill-residency-union-compact!
                      3 4 8 (u32vector 0 1) (f32vector 0.5 0.5) e2s 4 2 39322 2 2)))
        (cf-assert-eq! "cmp-short-cd" cd 0) (cf-assert-false! "cmp-short-ren" ren?))
      (let-values (((zw cd rp re ren? pp)
                    (wave-residency-convergence-compact-for-config!
                      'not-cfg 2 4 8 (u32vector 0 1 2 3 0 1 4 5)
                      (f32vector 0.4 0.3 0.2 0.1 0.5 0.3 0.1 0.1) e2s 4 39322 2 1)))
        (cf-assert-eq! "cmp-badcfg" cd 0))
      ;; 3 rows: row0 resident-ok (drops cold 2,3), row1 0-resident (votes cold 4,5 -> keeps admitted), row2 spine (exact)
      (let ((ids (u32vector 0 1 2 3   4 5 6 7   0 4 6 7))
            (ws  (f32vector 0.4 0.35 0.15 0.10  0.5 0.25 0.15 0.10  0.4 0.3 0.2 0.1)))
        (let-values (((zw cd rp re ren? pp)
                      (wave-residency-convergence-compact-for-config!
                        (.o prefill-cold-union-cap: 2) 3 4 8 ids ws e2s 4 39322 2 2)))
          (cf-assert-true! "cmp-ren"   ren?)
          (cf-assert-true! "cmp-cd>0"  (fx> cd 0))
          (cf-assert-true! "cmp-l1-r0" (fl< (flabs (fl- (%f32-row-mass ws 0 4) 1.0)) 0.001))
          ;; Spine row 2 untouched
          (cf-assert-eq!   "cmp-sp-e"  (u32vector-ref ids 11) 7))))

    ;; B=1 resident-first prune: ZeroUlpExact descending merge + BKL resident-only prune + L1 preservation
    (let ((e2s (s32vector 0 1 -1 -1 -1)))
      (let-values (((ke kw zw cd ren?) (live-b1-resident-first-prune '(0 1 2 3) '(0.4 0.3 0.2 0.1) e2s 65536 2)))
        (cf-assert-eq! "b1-0ulp-len" (length ke) 4)
        (cf-assert-eq! "b1-0ulp-cd"  cd 0)
        (cf-assert-false! "b1-0ulp-ren" ren?))
      (let-values (((ke kw zw cd ren?) (live-b1-resident-first-prune '(0 1 2 3 -1) '(0.4 0.3 0.2 0.1 0.0) e2s 39322 2)))
        (cf-assert-eq! "b1-bkl-len" (length ke) 2)
        (cf-assert-eq! "b1-bkl-zw"  zw 1)
        (cf-assert-eq! "b1-bkl-cd"  cd 2)
        (cf-assert-true! "b1-bkl-ren" ren?)
        (cf-assert-true! "b1-bkl-l1" (fl< (flabs (fl- (apply fl+ kw) 1.0)) 0.001))))

    ;; 5. Multi-turn folded-prefix subset reuse (both small <=8 linear & >8 O(M+N) hash paths)
    (cf-assert-false! "fold-noc"   (live-fold-reuse-cached-prefix? #f '(1 2) '(1)))
    (cf-assert-true!  "fold-sm-ok" (live-fold-reuse-cached-prefix? #t '(1 2 3) '(2 1)))
    (cf-assert-false! "fold-sm-no" (live-fold-reuse-cached-prefix? #t '(1 2 3) '(2 9)))
    (cf-assert-true!  "fold-lg-ok" (live-fold-reuse-cached-prefix? #t '(1 2 3 4 5 6 7 8 9 10) '(10 3 1)))
    (cf-assert-false! "fold-lg-no" (live-fold-reuse-cached-prefix? #t '(1 2 3 4 5 6 7 8 9 10) '(10 99)))

    ;; 6. Breaker-harmonic envelope budget & zero-stall handoff / active-wave free-fill gates
    (cf-assert-eq! "rtrip-0"  (live-hardware-r-trip-mib 0) 0)
    (cf-assert-eq! "rtrip-32" (live-hardware-r-trip-mib 32768) 3046)
    (cf-assert-eq! "env-cln"  (live-adaptive-envelope-budget-mib 32768 12350 1638 21300 4200 0 0 76 60 3072 1024) 8280)
    (cf-assert-eq! "env-swp"  (live-adaptive-envelope-budget-mib 32768 12350 1638 21300 4200 0 1 76 60 3072 1024) 4200)
    (cf-assert-eq! "env-crt"  (live-adaptive-envelope-budget-mib 32768 12350 1638 21300 4200 2 0 76 60 3072 1024) 4200)
    (cf-assert-false! "ho-bkl" (live-handoff-midturn-swap-admissible? #t 39322))
    (cf-assert-true!  "ho-ex"  (live-handoff-midturn-swap-admissible? #t 65536))
    (cf-assert-eq!    "ff-bkl0" (live-handoff-free-fill-cap #t 39322 24 64) 0)
    (cf-assert-eq!    "ff-bkl2" (live-handoff-free-fill-cap #t 39322 10 64) 2)
    (cf-assert-eq!    "ff-ex6"  (live-handoff-free-fill-cap #t 65536 10 64) 6)
    (cf-assert-false! "ts-bkl" (live-topic-shift-reclaim-admissible? #t 39322))
    (cf-assert-true!  "ts-ex"  (live-topic-shift-reclaim-admissible? #t 65536))
    (cf-assert-true!  "aw-pf"  (live-active-wave-free-fill-admissible? #t 4 10 64 2))
    (cf-assert-false! "aw-pf0" (live-active-wave-free-fill-admissible? #t 4 24 64 2))
    (cf-assert-true!  "aw-dc"  (live-active-wave-free-fill-admissible? #f 1 35 64 2))
    (cf-assert-false! "aw-dc0" (live-active-wave-free-fill-admissible? #f 1 36 64 2)))

  worker-step!:
  (lambda (_ctx wid _iter)
    (let ((p (active-serve-headroom-proto)))
      (cf-assert-true! "p8-sealed" (wave-residency-convergence-sealed?))
      (cf-assert-true! "p8-valid"  (wave-residency-convergence-spec-object-valid? p))
      (cf-assert-true! "p8-b1"     (wave-residency-convergence-b1-admissible-for-config? p 1 (fx+ 52 wid) 128 39322))
      (cf-assert-true! "p8-fold"   (live-fold-reuse-cached-prefix? #t '(1 2 3 4 5 6 7 8 9 10) (list (fx+ 1 (fxmodulo wid 10)))))
      (cf-assert-eq!   "p8-rtrip"  (live-hardware-r-trip-mib 32768) 3046)))

  check-state!:
  (lambda (st tag)
    (let ((flr   (cf-state-int  st "bklFloorQ16"))
          (gen   (cf-state-int  st "configGen"))
          (rows  (cf-state-int  st "compactedRows"))
          (zmut? (cf-state-bool st "zeroUlpMutationObserved"))
          (swpb? (cf-state-bool st "swapBudgetBreachObserved"))
          (seal? (cf-state-bool st "contractSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":flr")  flr 39322)
      (cf-assert-true!  (string-append tag ":gen")  (fx>= gen 0))
      (cf-assert-true!  (string-append tag ":rows") (fx>= rows 0))
      (cf-assert-false! (string-append tag ":no-zmut") zmut?)
      (cf-assert-false! (string-append tag ":no-swpb") swpb?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (wave-residency-convergence-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! StdAlgorithmsWaveResidencyConvergenceSafetySpec. args))
