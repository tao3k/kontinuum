;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu POO Prototype & Contract Session Objects for `Models.MtlGraph`
;;; (`models/mtl-graph/objects.ss`, `< 150 LOC`, pure `:clan/poo` + `Std.Contracts`).

(import (only-in :clan/poo/object .def .o .@ .has? .ref object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 ShannonSourceChannelContractMixin.
                 QuaternaryStateManifoldMixin.
                 ThermodynamicContinuumMixin.
                 engine-contract-admissible?
                 engine-capabilities)
        (only-in :tao3k/kontinuum/std/protocols/syntax
                 def-feature-assembly
                 feature-assembly-enabled?)
        (prefix-in "./features/mcone/complete-exports.ss" mcone.)
        "./func.ss"
        "./session-lineage.ss"
        "./whitebox-repulsion-session.ss"
        "./registry.ss")

(export
  MtlGraphEngineProto.
  MtlGraphWithMcone.
  MtlGraphSessionProto.
  mtl-graph-engine-admissible?
  mtl-graph-engine-capabilities
  mtl-graph-poo-session?
  mtl-graph-session-admitted?
  unwrap-mtl-graph-session
  wrap-mtl-graph-poo-session
  open-mtl-graph-poo-session
  (import: "./func.ss")
  (import: "./session-lineage.ss")
  (import: "./whitebox-repulsion-session.ss")
  (import: "./registry.ss"))

(declare (block) (standard-bindings) (extended-bindings))

;; First-class POO Engine Prototype inheriting all three foundational
;; Beyond-Transformer `Std.Contracts` mixins (Shannon Source-Channel,
;; Quaternary Right-Affine Manifold, and 5-Tier Thermodynamic Continuum).
(.def (MtlGraphEngineProto. self
        [ShannonSourceChannelContractMixin.
         QuaternaryStateManifoldMixin.
         ThermodynamicContinuumMixin.])
  feature-name:           'mtl-graph-declarative-engine
  implementation-name:    'edvm-poo-mtl-graph-engine
  zero-ulp-exact?:        #t
  substrate-id:           'apple-silicon-uma-shannon-channel
  full-obligation-mask:   #b1111
  obligation-dep-masks:   '(#b0001 #b0010 #b0100 #b1000)
  tau-cert-mnats-ceiling: 105)

;; Declarative Yuanxu Feature Assembly attaching `(+mcone)` onto `MtlGraphEngineProto.`.
(def-feature-assembly MtlGraphWithMcone.
  base: MtlGraphEngineProto.
  enable:
    ((mcone (.o (refine := mcone.EnableMconeCompleteFeature)) #t)))

(def (mtl-graph-engine-admissible?) => :boolean
  (and (engine-contract-admissible? MtlGraphEngineProto. #f)
       (feature-assembly-enabled? MtlGraphWithMcone. 'mcone)
       (object? (.@ MtlGraphWithMcone. mcone))
       #t))

(def (mtl-graph-engine-capabilities) => :list
  (let ((xs (engine-capabilities MtlGraphEngineProto.)))
    (if (list? xs) xs '())))

;; First-class POO Model Session Prototype wrapping the unboxed runtime session
;; vector while preserving zero-overhead unwrapping for hot GPU wave dispatches.
(.def (MtlGraphSessionProto. self [MtlGraphEngineProto.])
  role:        'mtl-graph-poo-session
  session-vec: #f)

(def (mtl-graph-poo-session? x) => :boolean
  (and (object? x)
       (.has? x session-vec)
       (mtl-graph-session-vector? (.ref x 'session-vec))))

(def (mtl-graph-session-admitted? x) => :boolean
  (or (mtl-graph-session-vector? x)
      (mtl-graph-poo-session? x)))

(def (unwrap-mtl-graph-session x)
  (if (mtl-graph-poo-session? x)
    (.ref x 'session-vec)
    x))

(def (wrap-mtl-graph-poo-session raw-sess)
  (let ((v (unwrap-mtl-graph-session raw-sess)))
    (unless (mtl-graph-session-vector? v)
      (error "wrap-mtl-graph-poo-session: expected valid model session vector" raw-sess))
    (let ((obj (.o (:: self MtlGraphSessionProto.)
                   (mcone := (.@ MtlGraphWithMcone. mcone))
                   (session-vec := v)
                   (arch := (model-session-arch v))
                   (vocab-size := (model-session-vocab-size v))
                   (op-count := (model-session-op-count v))
                   (reset! := (lambda () (model-session-reset! v)))
                   (begin-chat! := (lambda (prompt . rest)
                                     (apply model-session-begin-chat! v prompt rest)))
                   (next-piece! := (lambda rest
                                     (apply model-session-next-piece! v rest)))
                   (close! := (lambda () (model-session-close! v))))))
      (force-object obj)
      obj)))

(def (open-mtl-graph-poo-session gguf-path
                                 (max-seq-len 2048)
                                 (tok-gguf-path #f)
                                 (machine-profile #f))
  (wrap-mtl-graph-poo-session
    (open-model-session-for-platform gguf-path max-seq-len tok-gguf-path machine-profile)))
