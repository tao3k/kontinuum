;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu POO Root Prototype & Declarative Feature Assembly for `Server.Wire`
;;; (`server/wire/objects.ss`, `< 90 LOC`, pure `:clan/poo` + `Std.Contracts`).

(import (only-in :clan/poo/object .def .o object?)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 ShannonSourceChannelContractMixin.
                 engine-contract-admissible?)
        (only-in :tao3k/kontinuum/std/protocols/syntax
                 def-feature-assembly
                 feature-assembly-enabled-list
                 feature-assembly-enabled?)
        (prefix-in "./features/token-codec/objects.ss" tc.)
        (prefix-in "./features/route-dispatch/objects.ss" rd.)
        (prefix-in "./features/http-framework/objects.ss" hf.)
        "./func.ss")

(export
  WireProto.
  WireWithFeatures.
  wire-plane-admissible?
  wire-enabled-features
  wire-feature-enabled?
  (import: "./func.ss"))

(declare (block) (standard-bindings) (extended-bindings))

(.def (WireProto. self [ShannonSourceChannelContractMixin.])
  feature-name:        'server-wire-transport-codec
  implementation-name: 'poo-http-sse-wire-framing
  zero-ulp-exact?:     #t
  substrate-id:        'loopback-and-socket-wire-channel)

(def-feature-assembly WireWithFeatures.
  base: WireProto.
  enable:
    ((token-codec    (.o (refine := tc.EnableTokenCodec))    #t)
     (route-dispatch (.o (refine := rd.EnableRouteDispatch)) #t)
     (http-framework (.o (refine := hf.EnableHttpFramework)) #t)))

(def (wire-enabled-features) => :list
  (feature-assembly-enabled-list WireWithFeatures.))

(def (wire-feature-enabled? (slot-name : :symbol)) => :boolean
  (feature-assembly-enabled? WireWithFeatures. slot-name))

(def (wire-plane-admissible?) => :boolean
  (and (engine-contract-admissible? WireProto. #f)
       (wire-feature-enabled? 'token-codec)
       (wire-feature-enabled? 'route-dispatch)
       (wire-feature-enabled? 'http-framework)
       (object? WireWithFeatures.)
       #t))
