;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical independent `Runtime.emmu` Yuanxu DI Module Interface (`ADR-0097`).
;;; Mirrors `poo-flow/modules/sandbox/interface.ss`: EMMU owns its own Runtime DI
;;; folder and composes `+super32`, `+strat-gdn`, and `+pipeline` explicitly under
;;; `./features/` via `mode: explicit` in `init.ss`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export Emmu
        (import: "types.ss")
        (import: "objects.ss"))

(.def Emmu
  identity: 'emmu
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.emmu
          kontinuum.cap.super32
          kontinuum.cap.stratified-gdn)
  core: (.o admissions: (.o)
            scope-contract: EmmuScopeType
            exports: EmmuExports.)
  features: '(super32
              strat-gdn
              pipeline
              fp16-kv
              int8-i8mm-kv
              mixed-kv-tier
              async-overlap
              merkle-hybrid
              spec-tree-verify
              metal-async-ffn
              batched-tree-emmu
              superwave-unify
              vpt-megawave-live
              tiered-pyramid-ring
              convergence-zerospill-wave
              unified-end2end-wave
              adaptive-serving-wave
              graded-sparse-serving
              ctx-governed-wave
              escape-residency-wave
              resumable-silicon-bank
              streaming-silicon-fabric
              durable-streaming-checkpoint
              graceful-drain-checkpoint))
