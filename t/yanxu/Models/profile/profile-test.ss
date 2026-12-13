;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        :tao3k/kontinuum/runtime/inference-engine/weight-binding-core)
(export models-profile-test)

(def models-profile-test
  (test-suite "Models.profile"
    (test-case "Base ModelProfile. mixes cleanly with existing ModelSpecs and lowers fail-closed"
      (let* ((pmod    (.get Models profile))
             (base    (.get pmod ModelProfile.))
             (derive  (.get pmod derive-model-profile))
             (lower   (.get pmod lower-model-profile))
             (llama   (.get (.get Models llama) LlamaSpec.))
             (mla-moe (.get (.get Models mla-moe) SparseMLAMoESpec.))
             (t-def   (lower base 0))
             ;; Mix existing LlamaSpec. onto ModelProfile. with ZERO boilerplate!
             (t-llama (lower (.mix llama base) 1))
             ;; Mix existing SparseMLAMoESpec. + 1 slot override onto ModelProfile.
             (t-mla   (lower (.mix (.o ffn-kind: 'sparse-moe) mla-moe base) 1)))
        (check (compiled-weight-binding-table-digest-fnv64 t-def) =>
               (weight-binding-entries-digest-fnv64 +universal-default-weight-bindings+ 0))
        (check (validate-compiled-weight-binding-table t-llama) => '())
        (check (validate-compiled-weight-binding-table t-mla) => '())
        ;; Lean Thm 1: changing profile-id/name/generation preserves canonical digest!
        (let* ((ren   (derive base '((profile-id . opaque-model-alias))))
               (t-ren (lower ren 99)))
          (check (compiled-weight-binding-table-digest-fnv64 t-ren)
                 => (compiled-weight-binding-table-digest-fnv64 t-def)))
        ;; Quint M5: dropping a required weight role MUST fail closed!
        (let* ((broken-entries (filter (lambda (e) (not (eq? (weight-binding-entry-role e) 'attn-q)))
                                       +universal-default-weight-bindings+))
               (broken-cfg     (derive base `((weight-bindings . ,broken-entries)))))
          (check-exception (lower broken-cfg 1) error?))
        ;; Unsafe printf specifier / path traversal MUST fail closed!
        (let* ((bad-pat (weight-binding-entry 'attn-q 'gqa-only 'identity +wflag-required+
                                              "blk.%s.attn_q.weight" ""))
               (bad-cfg (derive base `((weight-bindings . ,(cons bad-pat +universal-default-weight-bindings+))))))
          (check-exception (lower bad-cfg 1) error?))))))
