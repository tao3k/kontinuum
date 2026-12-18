;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/inference/objects.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/inference/objects)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def (%backend-id->sym id)
  (cond ((fx= id 0) 'baseline-sim)
        ((fx= id 1) 'graph-capture)
        ((fx= id 2) 'persistent-megakernel)
        (else 'invalid-backend)))

(def (%tiering-id->sym id)
  (cond ((fx= id 0) 'hbm-only)
        ((fx= id 1) 'eta-predictive)
        ((fx= id 2) 'disaggregated-rdma)
        (else 'invalid-tiering)))

(.def (ProfilesInferenceGovernanceSpec. @ ConformanceFunflowSpec.)
  target-name:          "profiles-inference-governance-floor-and-catalog-safety"
  source-path:          "profiles/inference/objects.ss"
  boundary-probe-id:    "profiles-inference-governance-floor-and-catalog-safety:bounds"
  concurrency-probe-id: "profiles-inference-governance-floor-and-catalog-safety:p8-storm"
  attack-probe-id:      "profiles-inference-governance-floor-and-catalog-safety:attack:floor-weaken"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((bt  (%backend-id->sym (cf-jint (cf-jref st "backendTierId"))))
           (kt  (%tiering-id->sym (cf-jint (cf-jref st "kvTieringId"))))
           (rpc (cf-jbool (cf-jref st "requirePooContract")))
           (rbi (cf-jbool (cf-jref st "requireBatchInv")))
           (rfp (cf-jbool (cf-jref st "requireFormalProof")))
           (cnt (cf-jint (cf-jref st "catalogCount")))
           (sl  (.o backend-tier: bt
                    kv-tiering-mode: kt
                    require-poo-contract?: rpc
                    require-batch-invariance?: rbi
                    require-formal-proof?: rfp)))
      (cf-assert-true! "replay-slots-floor-ok" (kontinuum-slots-satisfy-governance-floor? sl))
      (cf-assert-eq! "replay-catalog-count" (length (list-model-profiles)) cnt)))

  boundary-check!:
  (lambda ()
    ;; 1. Monotonic boolean meet truth table & Band-5 governance floor
    (cf-assert-false! "meet-ff" (monotonic-require-meet #f #f))
    (cf-assert-true! "meet-ft" (monotonic-require-meet #f #t))
    (cf-assert-true! "meet-tf" (monotonic-require-meet #t #f))
    (cf-assert-true! "meet-tt" (monotonic-require-meet #t #t))
    (cf-assert-true! "defaults-floor-ok" (kontinuum-slots-satisfy-governance-floor? KontinuumDefaultSlots))
    (cf-assert-true! "gov-floor-true" (.@ KontinuumGovernanceFloor require-poo-contract?))
    (cf-assert-eq! "slot-specs-count" (length KontinuumSlotSpecs) 5)

    ;; 2. Slot value domain checks & weakened/invalid slot rejections
    (for-each (lambda (v) (cf-assert-true! "bt-ok" (kontinuum-slot-value-valid? 'backend-tier v)))
              '(baseline-sim graph-capture persistent-megakernel))
    (cf-assert-false! "bt-bad" (kontinuum-slot-value-valid? 'backend-tier 'unsafe-raw))
    (for-each (lambda (v) (cf-assert-true! "kt-ok" (kontinuum-slot-value-valid? 'kv-tiering-mode v)))
              '(hbm-only eta-predictive disaggregated-rdma))
    (cf-assert-false! "kt-bad" (kontinuum-slot-value-valid? 'kv-tiering-mode 'swap-only))
    (cf-assert-true! "assur-bool" (kontinuum-slot-value-valid? 'require-poo-contract? #t))
    (cf-assert-false! "assur-nonbool" (kontinuum-slot-value-valid? 'require-poo-contract? 1))
    (cf-assert-false! "unknown-slot" (kontinuum-slot-value-valid? 'bogus-slot #t))

    (cf-assert-false! "floor-non-obj" (kontinuum-slots-satisfy-governance-floor? #f))
    (cf-assert-false! "floor-missing-slot" (kontinuum-slots-satisfy-governance-floor? (.o backend-tier: 'baseline-sim)))
    (cf-assert-false! "floor-weakened"
      (kontinuum-slots-satisfy-governance-floor? (.cc KontinuumDefaultSlots require-poo-contract?: #f)))
    (cf-assert-false! "floor-bad-backend"
      (kontinuum-slots-satisfy-governance-floor? (.cc KontinuumDefaultSlots backend-tier: 'bad)))
    (cf-assert-false! "floor-bad-tiering"
      (kontinuum-slots-satisfy-governance-floor? (.cc KontinuumDefaultSlots kv-tiering-mode: 'bad)))

    ;; 3. 3-axis orthogonal profile registry resolution
    (for-each (lambda (k) (cf-assert-true! "reg-hit" (and (resolve-kontinuum-profile k) #t)))
              '(exec.baseline-sim exec.graph-capture exec.persistent-megakernel
                tiering.hbm-only tiering.eta-predictive tiering.disaggregated-rdma
                assurance.contract-verified assurance.batch-invariant assurance.formal-bounded))
    (cf-assert-false! "reg-miss" (resolve-kontinuum-profile 'exec.unknown))
    (cf-assert-false! "reg-nonsym" (resolve-kontinuum-profile "exec.baseline-sim"))

    ;; 4. Model profile catalog uniqueness, canonical keys, aliases, and strict fail-closed lookup
    (cf-assert-true! "catalog-unique" (model-profile-catalog-unique-keys?))
    (cf-assert-true!  "ckpt-dir-ok"   (string=? (model-profile-checkpoint-dir (.o checkpoint-dir: "ckpt/a")) "ckpt/a"))
    (cf-assert-false! "ckpt-dir-emp"  (model-profile-checkpoint-dir (.o checkpoint-dir: "")))
    (cf-assert-true!  "ckpt-file-ok"  (string=? (model-profile-checkpoint-file (.o checkpoint-file: "model.gguf")) "model.gguf"))
    (cf-assert-false! "ckpt-file-emp" (model-profile-checkpoint-file (.o checkpoint-file: "")))
    (cf-assert-true!  "dflash-dir-ok" (string=? (model-profile-dflash-dir (.o dflash-dir: "dflash-gemma4-26b")) "dflash-gemma4-26b"))
    (cf-assert-false! "dflash-dir-emp"(model-profile-dflash-dir (.o dflash-dir: "")))
    (cf-assert-true!  "ckpt-rel-both" (string=? (model-profile-checkpoint-relpath (.o checkpoint-dir: "ckpt/a" checkpoint-file: "model.gguf")) "ckpt/a/model.gguf"))
    (cf-assert-true!  "ckpt-rel-dir"  (string=? (model-profile-checkpoint-relpath (.o checkpoint-dir: "ckpt/a" checkpoint-file: "")) "ckpt/a"))
    (cf-assert-true!  "dh-rel-ok"     (string=? (model-profile-decision-head-relpath (.o checkpoint-dir: "ckpt/a" decision-head-file: "head.bin")) "ckpt/a/head.bin"))
    (cf-assert-false! "dh-rel-emp"    (model-profile-decision-head-relpath (.o checkpoint-dir: "ckpt/a" decision-head-file: "")))
    (let ((keys (list-model-profiles)))
      (cf-assert-eq! "catalog-len" (length keys) 19)
      (for-each (lambda (k)
                  (let ((p (resolve-model-profile/strict k)))
                    (cf-assert-true! "cat-obj" (object? p))))
                keys))
    (for-each (lambda (alias)
                (cf-assert-true! "alias-obj" (object? (resolve-model-profile/strict alias))))
              '(qwen4-moe deepseek-v3 llama4-moe gemma4 gemma4-moe gemma4-dense))
    (cf-assert-false! "model-miss" (resolve-model-profile 'nonexistent-model))
    (cf-assert-rejects! "strict-miss" (lambda () (resolve-model-profile/strict 'nonexistent-model)))
    (cf-assert-rejects! "strict-nonsym" (lambda () (resolve-model-profile/strict "qwen4-moe"))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((k (fxmodulo (fx+ tid iter) 4))
           (alias (cond ((fx= k 0) 'qwen4-moe) ((fx= k 1) 'deepseek-v3) ((fx= k 2) 'llama4-moe) (else 'gemma4-dense))))
      (cf-assert-true! "w-model-ok" (object? (resolve-model-profile/strict alias)))
      (cf-assert-true! "w-reg-ok" (and (resolve-kontinuum-profile 'assurance.formal-bounded) #t))
      (cf-assert-true! "w-floor-ok" (kontinuum-slots-satisfy-governance-floor? KontinuumDefaultSlots))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((bt  (%backend-id->sym (cf-jint (cf-jref final-st "backendTierId"))))
           (kt  (%tiering-id->sym (cf-jint (cf-jref final-st "kvTieringId"))))
           (rpc (cf-jbool (cf-jref final-st "requirePooContract")))
           (bad (.o backend-tier: bt
                    kv-tiering-mode: kt
                    require-poo-contract?: rpc
                    require-batch-invariance?: #f
                    require-formal-proof?: #f)))
      (cf-assert-false! "attack-floor-rejected" (kontinuum-slots-satisfy-governance-floor? bad))
      (cf-assert-rejects! "attack-unknown-model" (lambda () (resolve-model-profile/strict 'forged-model))))))

(def (main . args)
  (conformance-funflow-main! ProfilesInferenceGovernanceSpec. args))
