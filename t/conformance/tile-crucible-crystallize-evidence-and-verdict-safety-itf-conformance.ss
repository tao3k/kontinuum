;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-crucible/crystallize.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .mix .cc force-object)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-crucible/crystallize)

(include "conformance-funflow-runner.ss")

(def (%mk-base-op)
  (.mix Fp16HighThroughput. IdentityPrologue. QuantQ4_0.
        NarrowVerify8Pad4Schedule. LinearStoreEpilogue. PairedKVerifyMatrixOp.))

(def (%mk-special-op lo hi)
  (.cc (.mix Fp32ZeroUlp. RmsNormQ8Prologue. QuantQ8_0.
             MegaPrefill64Schedule. SwiGluEpilogue. PairedKMegaMatrixOp.)
       bm: 32 bn: 64 bk: 32 bank-pad: 8 warps: 4 min-batch: 1 max-batch: 64
       custom-tag: 'wave32-special
       transforms: (list 'relu 'silu (list 'scale 0.5) (list 'bias 0.25)
                         (list 'softcap 30.0) (list 'clamp lo hi))))

(def (%mk-winner op m n k us roof)
  (.o batch-m:             m
      dim-n:               n
      dim-k:               k
      winner-pso:          (.@ op pso-name)
      winner-content-key:  (.@ op content-key)
      measured-us:         us
      dram-roof-pct:       roof
      dominant-bottleneck: 'memory-transfer-bound))

(def (%mk-report cid is-admitted? winners)
  (.o crucible-id:        cid
      admitted?:          is-admitted?
      reason:             (if is-admitted? 'ok 'formal-gate-rejected)
      formal-gate:        (.o admitted?:          is-admitted?
                              reason:             (if is-admitted? 'ok 'failed)
                              policy:             'cas-skip-unchanged
                              dag-digest:         "deadbeef01234567"
                              total-formal-nodes: 1
                              l1-hits:            1
                              l2-hits:            0
                              skipped-count:      0
                              executed-count:     0
                              premise-bridge-ok?: #t
                              elapsed-ms:         1
                              node-fingerprints:  '())
      candidate-count:    (length winners)
      invariant-l1-hits:  1
      trials-executed:    (length winners)
      all-invariants-ok?: is-admitted?
      trial-receipts:     '()
      pareto-winners:     winners))

(.def (TileCrucibleCrystallizeSpec. @ ConformanceFunflowSpec.)
  target-name:          "tile-crucible-crystallize-evidence-and-verdict-safety"
  source-path:          "kernel/tile-crucible/crystallize.ss"
  boundary-probe-id:    "tile-crucible-crystallize-evidence-and-verdict-safety:mixin-json-transform-cal-and-atomic-write-bounds"
  concurrency-probe-id: "tile-crucible-crystallize-evidence-and-verdict-safety:concurrent-8thread-crystallize-and-json-storm"
  attack-probe-id:      "tile-crucible-crystallize-evidence-and-verdict-safety:attack:unadmitted-report-bad-clamp-or-nonpos-calibration-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let ((adm (cf-jbool (cf-jref st "admitted")))
          (wc  (cf-jint (cf-jref st "winnerCount")))
          (uc  (cf-jint (cf-jref st "uniqueOpCount")))
          (lo  (cf-jint (cf-jref st "clampLo")))
          (hi  (cf-jint (cf-jref st "clampHi")))
          (cal (cf-jint (cf-jref st "calFactorMilli"))))
      (cf-assert-true! "trace-admitted" adm)
      (cf-assert-true! "trace-unique-le-win" (and (fx>= uc 1) (fx<= uc wc)))
      (cf-assert-true! "trace-clamp-ordered" (fx<= lo hi))
      (cf-assert-true! "trace-cal-pos" (fx> cal 0))
      (let* ((op1 (%mk-base-op))
             (op2 (%mk-special-op (exact->inexact lo) (exact->inexact hi)))
             (w1  (%mk-winner op1 8 1024 1024 42.0 78.5))
             (w2  (%mk-winner op2 16 1024 1024 55.0 82.0))
             (w3  (%mk-winner op1 32 1024 1024 70.0 84.0))
             (rep (%mk-report 'trace-crucible #t (if (fx> wc 1) (list w1 w2 w3) (list w1))))
             (f   (/ (exact->inexact cal) 1000.0))
             (art (crystallize-crucible-pareto-module (list op1 op2) rep
                    base-calibration: (make-tile-solver-calibration f f f))))
        (cf-assert-true! "trace-art-contract" (element? CrystallizedModuleArtifactContract art))
        (cf-assert-true! "trace-dedup" (fx<= (.@ art unique-op-count) (.@ art winner-count))))))

  boundary-check!:
  (lambda ()
    (reset-tile-crystallize-fault-count!)
    (cf-assert-eq! "fault-count-0" (tile-crystallize-fault-count) 0)

    ;; 1. All 6 mixin symbol resolution tables & base/override emission
    (let* ((op-base (%mk-base-op))
           (op-spec (%mk-special-op -6.0 6.0))
           (op-alt1 (.mix Fp16HighThroughput. RopeRotatePrologue. QuantQ4_K.
                          NarrowVerify16Pad4Schedule. WarpArgmaxEpilogue. ZeroShiftHoistedGemvOp.))
           (op-alt2 (.mix Fp16HighThroughput. SparseIndexGatherPrologue. QuantQ5_K.
                          HoistedGemv1Schedule. SoftcapArgmaxEpilogue. RecurrentGdnTileOp.))
           (op-alt3 (.mix Fp16HighThroughput. IdentityPrologue. QuantQ6_K.
                          NarrowVerify8W4Schedule. ClosedSetShortlistEpilogue. AttentionSuperTileOp.))
           (op-alt4 (.mix Fp16HighThroughput. IdentityPrologue. QuantIQ4_XS.
                          HoistedGemv2Schedule. LinearStoreEpilogue. PairedKVerifyMatrixOp.))
           (op-alt5 (.mix Fp16HighThroughput. IdentityPrologue. QuantQ2Lm64.
                          NarrowVerify16Pad0Schedule. LinearStoreEpilogue. PairedKVerifyMatrixOp.))
           (op-alt6 (.mix Fp16HighThroughput. IdentityPrologue. QuantFp16.
                          NarrowVerify32Pad4Schedule. LinearStoreEpilogue. PairedKVerifyMatrixOp.)))
      (cf-assert-eq! "sym-prec-fp16" (cdr (assq 'precision (resolve-op-mixin-symbols op-base))) 'Fp16HighThroughput.)
      (cf-assert-eq! "sym-prec-fp32" (cdr (assq 'precision (resolve-op-mixin-symbols op-spec))) 'Fp32ZeroUlp.)
      (cf-assert-eq! "sym-pro-rope"  (cdr (assq 'prologue (resolve-op-mixin-symbols op-alt1))) 'RopeRotatePrologue.)
      (cf-assert-eq! "sym-pro-sp"    (cdr (assq 'prologue (resolve-op-mixin-symbols op-alt2))) 'SparseIndexGatherPrologue.)
      (cf-assert-eq! "sym-q-q4k"     (cdr (assq 'quantizer (resolve-op-mixin-symbols op-alt1))) 'QuantQ4_K.)
      (cf-assert-eq! "sym-q-q5k"     (cdr (assq 'quantizer (resolve-op-mixin-symbols op-alt2))) 'QuantQ5_K.)
      (cf-assert-eq! "sym-q-q6k"     (cdr (assq 'quantizer (resolve-op-mixin-symbols op-alt3))) 'QuantQ6_K.)
      (cf-assert-eq! "sym-q-iq4"     (cdr (assq 'quantizer (resolve-op-mixin-symbols op-alt4))) 'QuantIQ4_XS.)
      (cf-assert-eq! "sym-q-q2"      (cdr (assq 'quantizer (resolve-op-mixin-symbols op-alt5))) 'QuantQ2Lm64.)
      (cf-assert-eq! "sym-q-fp16"    (cdr (assq 'quantizer (resolve-op-mixin-symbols op-alt6))) 'QuantFp16.)
      (cf-assert-eq! "sym-sc-16p4"   (cdr (assq 'schedule (resolve-op-mixin-symbols op-alt1))) 'NarrowVerify16Pad4Schedule.)
      (cf-assert-eq! "sym-sc-hg1"    (cdr (assq 'schedule (resolve-op-mixin-symbols op-alt2))) 'HoistedGemv1Schedule.)
      (cf-assert-eq! "sym-sc-w4"     (cdr (assq 'schedule (resolve-op-mixin-symbols op-alt3))) 'NarrowVerify8W4Schedule.)
      (cf-assert-eq! "sym-sc-hg2"    (cdr (assq 'schedule (resolve-op-mixin-symbols op-alt4))) 'HoistedGemv2Schedule.)
      (cf-assert-eq! "sym-sc-16p0"   (cdr (assq 'schedule (resolve-op-mixin-symbols op-alt5))) 'NarrowVerify16Pad0Schedule.)
      (cf-assert-eq! "sym-sc-32p4"   (cdr (assq 'schedule (resolve-op-mixin-symbols op-alt6))) 'NarrowVerify32Pad4Schedule.)
      (cf-assert-eq! "sym-ep-warp"   (cdr (assq 'epilogue (resolve-op-mixin-symbols op-alt1))) 'WarpArgmaxEpilogue.)
      (cf-assert-eq! "sym-ep-scap"   (cdr (assq 'epilogue (resolve-op-mixin-symbols op-alt2))) 'SoftcapArgmaxEpilogue.)
      (cf-assert-eq! "sym-ep-cset"   (cdr (assq 'epilogue (resolve-op-mixin-symbols op-alt3))) 'ClosedSetShortlistEpilogue.)
      (cf-assert-eq! "sym-sk-hg"     (cdr (assq 'skeleton (resolve-op-mixin-symbols op-alt1))) 'ZeroShiftHoistedGemvOp.)
      (cf-assert-eq! "sym-sk-gdn"    (cdr (assq 'skeleton (resolve-op-mixin-symbols op-alt2))) 'RecurrentGdnTileOp.)
      (cf-assert-eq! "sym-sk-attn"   (cdr (assq 'skeleton (resolve-op-mixin-symbols op-alt3))) 'AttentionSuperTileOp.)

      ;; 2. JSON & S-expr round-trip for base and specialized ops
      (let* ((h-base (tile-op->dsl-spec-hash op-base))
             (j-spec (tile-op->dsl-spec-json op-spec))
             (parsed (call-with-input-string j-spec read-json))
             (s-base (tile-op->poo-def-sexpr-string op-base 'BaseTestOp.))
             (s-spec (tile-op->poo-def-sexpr-string op-spec 'SpecTestOp.)))
        (cf-assert-true! "base-hash" (hash-table? h-base))
        (cf-assert-true! "spec-json-parsed" (not (not parsed)))
        (cf-assert-true! "spec-has-transforms" (list? (cf-jref parsed "fused_transforms")))
        (cf-assert-true! "spec-has-overrides" (not (not (cf-jref parsed "overrides"))))
        (cf-assert-true! "base-sexpr-nonempty" (fx> (string-length s-base) 20))
        (cf-assert-true! "spec-sexpr-longer" (fx> (string-length s-spec) (string-length s-base))))

      ;; 3. Hardened transform-step validation rejects NaN, inverted clamp, non-pos softcap, unknown op
      (for-each
        (lambda (bad-xf)
          (let ((bad-op (.cc op-base transforms: (list bad-xf))))
            (cf-assert-true! "reject-bad-transform"
              (cf-rejects-error? (lambda () (tile-op->dsl-spec-hash bad-op))))))
        (list 123
              '(scale)
              (list 'scale +nan.0)
              '(bias)
              (list 'bias +inf.0)
              '(softcap 0.0)
              '(softcap -2.0)
              '(clamp 5.0 1.0)
              '(clamp 1.0)
              '(unknown-transform-op 1.0)))

      ;; 4. Winner crystallization & empty content-key / non-object guards
      (let* ((w1 (%mk-winner op-base 8 512 512 31.0 75.0))
             (w2 (%mk-winner op-spec 16 512 512 45.0 81.0))
             (w3 (%mk-winner op-base 32 512 512 60.0 85.0))
             (ent1 (crystallize-pareto-winner w1 op-base))
             (ent2 (crystallize-pareto-winner w2 op-spec proto-name: 'CustomWinnerOp.)))
        (cf-assert-true! "ent1-contract" (element? CrystallizedWinnerEntryContract ent1))
        (cf-assert-eq! "ent2-custom-name" (.@ ent2 proto-name) 'CustomWinnerOp.)
        (cf-assert-true! "reject-nonobj-winner"
          (cf-rejects-error? (lambda () (crystallize-pareto-winner 'not-obj op-base))))
        (cf-assert-true! "reject-nonobj-op"
          (cf-rejects-error? (lambda () (crystallize-pareto-winner w1 'not-obj))))
        (cf-assert-true! "reject-bad-pname"
          (cf-rejects-error? (lambda () (crystallize-pareto-winner w1 op-base proto-name: "not-sym"))))
        (let ((empty-ck-op (.cc op-base content-key: "")))
          (cf-assert-true! "reject-empty-ck"
            (cf-rejects-error? (lambda () (crystallize-pareto-winner w1 empty-ck-op)))))

        ;; 5. Module crystallization guards: unadmitted, non-object report, missing candidate, bad calibration
        (cf-assert-true! "reject-nonobj-report"
          (cf-rejects-error? (lambda () (crystallize-crucible-pareto-module (list op-base) 'not-a-report))))
        (cf-assert-true! "reject-unadmitted-report"
          (cf-rejects-error? (lambda () (crystallize-crucible-pareto-module (list op-base) (%mk-report 'bad #f (list w1))))))
        (cf-assert-true! "reject-bad-mod-id"
          (cf-rejects-error? (lambda () (crystallize-crucible-pareto-module (list op-base) (%mk-report 'ok #t (list w1)) module-id: "bad"))))
        (cf-assert-true! "reject-missing-candidate"
          (cf-rejects-error? (lambda () (crystallize-crucible-pareto-module (list op-base) (%mk-report 'ok #t (list w2))))))
        (cf-assert-true! "reject-nonpos-calibration"
          (cf-rejects-error? (lambda ()
                               (crystallize-crucible-pareto-module (list op-base) (%mk-report 'ok #t (list w1))
                                 base-calibration: (make-tile-solver-calibration 0.0 1.0 1.0)))))
        (cf-assert-true! "reject-nan-calibration"
          (cf-rejects-error? (lambda ()
                               (crystallize-crucible-pareto-module (list op-base) (%mk-report 'ok #t (list w1))
                                 base-calibration: (make-tile-solver-calibration +nan.0 1.0 1.0)))))

        ;; 6. Dedup + atomic write + path validation
        (let* ((rep (%mk-report 'wave32-dedup #t (list w1 w2 w3)))
               (art (crystallize-crucible-pareto-module (list op-base op-spec) rep))
               (tmp-out "/tmp/kont-wave32-crystallized-test.ss"))
          (cf-assert-eq! "art-winner-count" (.@ art winner-count) 3)
          (cf-assert-eq! "art-unique-count" (.@ art unique-op-count) 2)
          (cf-assert-true! "reject-bad-art-write"
            (cf-rejects-error? (lambda () (write-crystallized-pareto-module! 'not-art tmp-out))))
          (cf-assert-true! "reject-empty-path-write"
            (cf-rejects-error? (lambda () (write-crystallized-pareto-module! art ""))))
          (cf-assert-true! "reject-dir-path-write"
            (cf-rejects-error? (lambda () (write-crystallized-pareto-module! art "/tmp/"))))
          (let ((written (write-crystallized-pareto-module! art tmp-out)))
            (cf-assert-eq! "written-path-match" written tmp-out)
            (cf-assert-true! "written-file-exists" (host-storage-file-exists? tmp-out))
            (host-storage-delete-file tmp-out))))))

  properties:
  (list
    (cf-property 'valid-clamp-transforms-always-roundtrip-json
      (gen-fixnum-range -16 0)
      (lambda (_spec lo)
        (let* ((hi (fx+ lo 8))
               (op (%mk-special-op (exact->inexact lo) (exact->inexact hi)))
               (j  (tile-op->dsl-spec-json op)))
          (and (string? j) (fx> (string-length j) 20))))
      trials: 16 seed: 32201)
    (cf-property 'inverted-clamp-always-rejected
      (gen-fixnum-range 1 16)
      (lambda (_spec delta)
        (let ((bad-op (.cc (%mk-base-op) transforms: (list (list 'clamp (exact->inexact delta) 0.0)))))
          (cf-rejects-error? (lambda () (tile-op->dsl-spec-hash bad-op)))))
      trials: 16 seed: 32202))

  worker-setup:
  (lambda ()
    (let ((op1 (%mk-base-op))
          (op2 (%mk-special-op -4.0 4.0)))
      (force-object op1)
      (force-object op2)
      (cons op1 op2)))

  worker-step!:
  (lambda (ctx tid iter)
    (let* ((op1 (car ctx))
           (op2 (cdr ctx))
           (w1  (%mk-winner op1 (fx+ 4 tid) 512 512 25.0 72.0))
           (w2  (%mk-winner op2 (fx+ 8 iter) 512 512 40.0 80.0))
           (rep (%mk-report 'smp-crys #t (list w1 w2)))
           (art (crystallize-crucible-pareto-module (list op1 op2) rep)))
      (cf-assert-eq! "smp-win-2" (.@ art winner-count) 2)
      (cf-assert-eq! "smp-uniq-2" (.@ art unique-op-count) 2)))

  attack-check!:
  (lambda (final-st _doc)
    (let ((adm (cf-jbool (cf-jref final-st "admitted")))
          (lo  (cf-jint (cf-jref final-st "clampLo")))
          (hi  (cf-jint (cf-jref final-st "clampHi")))
          (cal (cf-jint (cf-jref final-st "calFactorMilli")))
          (us  (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (not adm) (fx> lo hi) (fx<= cal 0))
        (let ((op (%mk-base-op)))
          (cf-assert-true! "attack-rejects-unadmitted"
            (cf-rejects-error? (lambda () (crystallize-crucible-pareto-module (list op) (%mk-report 'atk #f '())))))
          (cf-assert-true! "attack-rejects-inverted-clamp"
            (cf-rejects-error? (lambda () (tile-op->dsl-spec-hash (.cc op transforms: (list (list 'clamp (exact->inexact lo) (exact->inexact hi))))))))
          (error "REJECTED_TILE_CRUCIBLE_CRYSTALLIZE_ATTACK" adm lo hi cal))))))

(def (main . args)
  (conformance-funflow-main! TileCrucibleCrystallizeSpec. args))
