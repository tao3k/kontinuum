;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-crucible/residency-tier-timing.ss`.

(import :std/sync/threads
        :std/sync/atomic
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/tile-crucible/hardware-timing
        :tao3k/kontinuum/kernel/tile-crucible/wave-boundary
        :tao3k/kontinuum/kernel/tile-crucible/wave-timing
        :tao3k/kontinuum/kernel/tile-crucible/residency-tier-timing)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def (%tier-id->sym id)
  (cond ((fx= id 0) 'hot-gpu)
        ((fx= id 1) 'warm-uma)
        ((fx= id 2) 'cold-bitplane)
        ((fx= id 3) 'packstore)
        (else 'invalid-tier)))

(def (%box-add! b delta)
  (let ((cur (atomic-box-ref b (memory-order acquire))))
    (atomic-box-set! b (fx+ cur delta) (memory-order release))))

(def (%make-leak-tracked-actuator (fail-on-stg-xfer? #f) (watch-nbytes -1))
  (let* ((base (make-deterministic-mock-tape-actuator))
         (frees (make-atomic-box 0))
         (watched-bid (make-atomic-box -1))
         (watched-freed (make-atomic-box #f))
         (act (.cc base
                   buf-alloc!:
                   (lambda (nbytes)
                     (let ((bid ((.@ base buf-alloc!) nbytes)))
                       (when (and (fx>= bid 0) (fx= nbytes watch-nbytes))
                         (atomic-box-set! watched-bid bid (memory-order release)))
                       bid))
                   buf-free!:
                   (lambda (bid)
                     (let ((rc ((.@ base buf-free!) bid)))
                       (when (fx= rc 0)
                         (%box-add! frees 1)
                         (when (fx= bid (atomic-box-ref watched-bid (memory-order acquire)))
                           (atomic-box-set! watched-freed #t (memory-order release))))
                       rc))
                   buf-xfer!:
                   (lambda (bid off vec len is-w)
                     (when (and fail-on-stg-xfer?
                                (fx= is-w 1)
                                (fx= bid (atomic-box-ref watched-bid (memory-order acquire))))
                       (error "injected staging buf-xfer failure" bid))
                     ((.@ base buf-xfer!) bid off vec len is-w)))))
    (values act frees watched-freed)))

(.def (TileCrucibleResidencyTierTimingSpec. @ ConformanceFunflowSpec.)
  target-name:          "tile-crucible-residency-tier-timing-and-buffer-safety"
  source-path:          "kernel/tile-crucible/residency-tier-timing.ss"
  boundary-probe-id:    "tile-crucible-residency-tier-timing-and-buffer-safety:bounds"
  concurrency-probe-id: "tile-crucible-residency-tier-timing-and-buffer-safety:p8-storm"
  attack-probe-id:      "tile-crucible-residency-tier-timing-and-buffer-safety:attack:same-tier-or-leak"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((src (cf-jint (cf-jref st "srcTierId")))
           (dst (cf-jint (cf-jref st "dstTierId")))
           (bm  (cf-jint (cf-jref st "batchM")))
           (kin (cf-jint (cf-jref st "dimIn")))
           (nmd (cf-jint (cf-jref st "dimMid")))
           (sb  (cf-jint (cf-jref st "stagingBytes")))
           (ss  (%tier-id->sym src))
           (ds  (%tier-id->sym dst)))
      (cf-assert-true! "replay-src-valid" (residency-tier-symbol-valid? ss))
      (cf-assert-true! "replay-dst-valid" (residency-tier-symbol-valid? ds))
      (cf-assert-true! "replay-tiers-distinct" (not (eq? ss ds)))
      (cf-assert-eq! "replay-staging-bytes" (explicit-staging-bytes-for-edge ss bm kin nmd) sb)))

  boundary-check!:
  (lambda ()
    ;; 1. Tier predicate, exact staging traffic formulas, and copy overhead guards
    (for-each (lambda (t) (cf-assert-true! "tier-ok" (residency-tier-symbol-valid? t)))
              '(hot-gpu warm-uma cold-bitplane packstore))
    (cf-assert-false! "tier-bad" (residency-tier-symbol-valid? 'disk-raw))
    (cf-assert-eq! "stg-uma" (explicit-staging-bytes-for-edge 'warm-uma 4 64 64) 1280)
    (cf-assert-eq! "stg-uma-large-b" (explicit-staging-bytes-for-edge 'warm-uma 128 64 64) 33280)
    (cf-assert-eq! "stg-cold" (explicit-staging-bytes-for-edge 'cold-bitplane 4 64 64) 9216)
    (cf-assert-eq! "stg-pack" (explicit-staging-bytes-for-edge 'packstore 8 64 64) 4352)
    (cf-assert-rejects! "stg-bad-tier" (lambda () (explicit-staging-bytes-for-edge 'bad 4 64 64)))
    (cf-assert-rejects! "stg-zero-b" (lambda () (explicit-staging-bytes-for-edge 'warm-uma 0 64 64)))
    (cf-assert-rejects! "stg-zero-k" (lambda () (explicit-staging-bytes-for-edge 'warm-uma 4 0 64)))
    (cf-assert-rejects! "stg-zero-n" (lambda () (explicit-staging-bytes-for-edge 'warm-uma 4 64 0)))

    (let ((ovh (compute-staged-copy-overhead-us 24000 24.0 3.2)))
      (cf-assert-true! "ovh-finite" (and (finite? ovh) (> ovh 4.1) (< ovh 4.3))))
    (cf-assert-rejects! "ovh-neg-bytes" (lambda () (compute-staged-copy-overhead-us -1 24.0 3.2)))
    (cf-assert-rejects! "ovh-zero-dma" (lambda () (compute-staged-copy-overhead-us 1024 0.0 3.2)))
    (cf-assert-rejects! "ovh-nan-dma" (lambda () (compute-staged-copy-overhead-us 1024 +nan.0 3.2)))
    (cf-assert-rejects! "ovh-neg-launch" (lambda () (compute-staged-copy-overhead-us 1024 24.0 -0.5)))

    ;; 2. Full 3-transition EMMU residency suite with staging-buffer reclaim tracking
    (let-values (((act frees _wf) (%make-leak-tracked-actuator #f -1)))
      (let* ((srep (compare-all-cross-tier-migrations!
                     actuator: act warmup-iters: 0 timed-iters: 1 max-rot: 2))
             (sjson (cross-tier-residency-suite->json srep))
             (ujson (cross-tier-uma-comparison->json (.@ srep warm-uma-to-hot-gpu))))
        (cf-assert-true! "suite-silent-blocked" (.@ srep all-silent-blocked?))
        (cf-assert-true! "suite-digest-parity" (.@ srep all-digest-parity?))
        (cf-assert-true! "suite-cow-intact" (.@ srep all-cow-intact?))
        (cf-assert-eq! "suite-count" (.@ srep transition-count) 3)
        (cf-assert-true! "suite-bytes-pos" (fx> (.@ srep total-staging-bytes-saved) 0))
        (cf-assert-true! "suite-us-pos" (> (.@ srep total-saved-migration-us) 0.0))
        (cf-assert-true! "uma-inv-ok" (cross-tier-comparison-invariants-ok? (.@ srep warm-uma-to-hot-gpu)))
        (cf-assert-true! "cold-inv-ok" (cross-tier-comparison-invariants-ok? (.@ srep cold-bitplane-to-hot-gpu)))
        (cf-assert-true! "pack-inv-ok" (cross-tier-comparison-invariants-ok? (.@ srep packstore-to-warm-uma)))
        (cf-assert-true! "suite-json-ok" (and (string? sjson) (fx> (string-length sjson) 100)))
        (cf-assert-true! "uma-json-ok" (and (string? ujson) (fx> (string-length ujson) 50)))
        (cf-assert-eq! "staging-buffers-freed-3" (atomic-box-ref frees (memory-order acquire)) 3)))

    ;; 3. Fail-closed rejections for invalid tiers, same-tier, bad iters/DMA, and unwind-protect leak-freedom
    (let-values (((act frees _wf) (%make-leak-tracked-actuator #f -1)))
      (let ((same-sp (.cc SparseMoeGateUpDownWaveSpec. prod-tier: 'hot-gpu cons-tier: 'hot-gpu))
            (bad-sp  (.cc SparseMoeGateUpDownWaveSpec. prod-tier: 'bogus-tier cons-tier: 'hot-gpu)))
        (cf-assert-rejects! "same-tier-rejected"
          (lambda () (compare-cross-tier-residency-migration! same-sp actuator: act warmup-iters: 0 timed-iters: 1)))
        (cf-assert-rejects! "unknown-tier-rejected"
          (lambda () (compare-cross-tier-residency-migration! bad-sp actuator: act warmup-iters: 0 timed-iters: 1)))
        (cf-assert-rejects! "neg-warmup-rejected"
          (lambda () (compare-cross-tier-residency-migration! SparseMoeGateUpDownWaveSpec. actuator: act warmup-iters: -1 timed-iters: 1)))
        (cf-assert-rejects! "zero-iters-rejected"
          (lambda () (compare-cross-tier-residency-migration! SparseMoeGateUpDownWaveSpec. actuator: act warmup-iters: 0 timed-iters: 0)))
        (cf-assert-rejects! "zero-maxrot-rejected"
          (lambda () (compare-cross-tier-residency-migration! SparseMoeGateUpDownWaveSpec. actuator: act warmup-iters: 0 timed-iters: 1 max-rot: 0)))
        (cf-assert-rejects! "nan-dma-rejected"
          (lambda () (compare-cross-tier-residency-migration! SparseMoeGateUpDownWaveSpec. actuator: act warmup-iters: 0 timed-iters: 1 staged-dma-gbps: +nan.0)))
        (cf-assert-false! "inv-non-obj" (cross-tier-comparison-invariants-ok? #f))
        (cf-assert-eq! "reject-no-spurious-frees" (atomic-box-ref frees (memory-order acquire)) 0)))

    (let* ((uma-stg (min (explicit-staging-bytes-for-edge
                           (.@ SparseMoeGateUpDownWaveSpec. prod-tier)
                           (.@ SparseMoeGateUpDownWaveSpec. batch-m)
                           (.@ SparseMoeGateUpDownWaveSpec. dim-in)
                           (.@ SparseMoeGateUpDownWaveSpec. dim-mid))
                         262144)))
      (let-values (((bad-act frees watched-freed) (%make-leak-tracked-actuator #t uma-stg)))
        (cf-assert-rejects! "xfer-err-propagates"
          (lambda () (compare-cross-tier-residency-migration!
                       SparseMoeGateUpDownWaveSpec. actuator: bad-act warmup-iters: 0 timed-iters: 1)))
        (cf-assert-true! "unwind-freed-stg-buf" (atomic-box-ref watched-freed (memory-order acquire)))
        (cf-assert-eq! "unwind-frees-eq-1" (atomic-box-ref frees (memory-order acquire)) 1))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((k (fxmodulo (fx+ tid iter) 3))
           (tier (cond ((fx= k 0) 'warm-uma) ((fx= k 1) 'cold-bitplane) (else 'packstore)))
           (b (explicit-staging-bytes-for-edge tier 4 64 64))
           (us (compute-staged-copy-overhead-us b 24.0 3.2)))
      (cf-assert-true! "w-bytes-pos" (fx> b 0))
      (cf-assert-true! "w-us-pos" (and (finite? us) (> us 3.2)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((src (%tier-id->sym (cf-jint (cf-jref final-st "srcTierId"))))
          (dst (%tier-id->sym (cf-jint (cf-jref final-st "dstTierId"))))
          (bm  (cf-jint (cf-jref final-st "batchM"))))
      (let-values (((act frees _wf) (%make-leak-tracked-actuator #f -1)))
        (cf-assert-rejects! "attack-same-tier-reject"
          (lambda () (compare-cross-tier-residency-migration!
                       (.cc SparseMoeGateUpDownWaveSpec. prod-tier: src cons-tier: dst)
                       actuator: act warmup-iters: 0 timed-iters: 1)))
        (cf-assert-rejects! "attack-zero-batch-reject"
          (lambda () (explicit-staging-bytes-for-edge src bm 64 64)))
        (cf-assert-eq! "attack-zero-frees" (atomic-box-ref frees (memory-order acquire)) 0)))))

(def (main . args)
  (conformance-funflow-main! TileCrucibleResidencyTierTimingSpec. args))
