;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/jepa-duplex-serving-bridge
;;; Plane:     Server.EpistemicPlane (Unidirectional Serving Consumer of `Runtime.Jepa`)
;;;
;;; Mounts Kontinuum's independent `Runtime.Jepa` framework (`runtime/jepa/`) and
;;; `:gerbil-parser` `GerbilParserJepaSynthesizerPort.` into the pure-Scheme
;;; `Server.EpistemicPlane` for duplex differential frame ingestion, multi-hop
;;; `:gerbil-ascent` provenance-gated actuation, `SRFI-226` one-shot approval
;;; continuation parking/resumption, and 6-tier self-accelerating turn execution.
;;;
;;; Strictly ZERO C/FFI imports, ZERO raw OS mutexes, strictly unidirectional
;;; (`Server -> Runtime.EpistemicCollapse -> Runtime.Jepa -> Std`).

(import (only-in :clan/poo/object .o .@)
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/selective-discharge
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/interface
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
                 GerbilParserJepaSynthesizerPort.))

(export
  (struct-out serving-jepa-duplex-session)
  create-serving-jepa-duplex-session
  serving-jepa-ingest-ring-frame!
  serving-jepa-execute-turn!
  serving-jepa-dispatch-action!
  serving-jepa-resume-action!
  serving-jepa-reject-action!
  serving-jepa-metrics-snapshot)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct serving-jepa-duplex-session
  ((jepa-rt          : jepa-world-runtime)
   (provenance-eng   : jepa-ascent-provenance-engine)
   (turn-graduator   : jepa-turn-graduator))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/server/epistemic-plane#serving-jepa-duplex-session)

(def (create-serving-jepa-duplex-session
       (dim : :fixnum := 32)
       (rank : :fixnum := 4)
       synthesizer-port: (sport GerbilParserJepaSynthesizerPort.))
  => serving-jepa-duplex-session
  (let* ((peng (create-jepa-ascent-provenance-engine))
         (jrt  (create-jepa-world-runtime dim rank provenance-engine: peng))
         (grad (create-jepa-turn-graduator jrt synthesizer-port: sport)))
    (make-serving-jepa-duplex-session jrt peng grad)))

(def (serving-jepa-ingest-ring-frame!
       (sess : serving-jepa-duplex-session)
       (tile-deltas-s32 : :s32vector)
       (tile-digests-s32 : :s32vector))
  => jepa-differential-frame-receipt
  (jepa-duplex-ingest-ring-frame!
    (serving-jepa-duplex-session-jepa-rt sess)
    tile-deltas-s32
    tile-digests-s32))

(def (serving-jepa-execute-turn!
       (sess : serving-jepa-duplex-session)
       (workflow-key : :string)
       (anchor-fvec : :f32vector)
       (current-fvec : :f32vector)
       (exact-decode-thunk : :procedure)
       ascent-constraint-flipped?: (ascent-flipped? : :boolean := #f))
  => jepa-turn-graduation-receipt
  (jepa-execute-graduating-turn!
    (serving-jepa-duplex-session-turn-graduator sess)
    workflow-key anchor-fvec current-fvec exact-decode-thunk
    ascent-constraint-flipped?: ascent-flipped?))

(def (serving-jepa-dispatch-action!
       (sess : serving-jepa-duplex-session)
       action-proto
       (driver-provenance : :symbol)
       (actuate-thunk : :procedure)
       explicit-user-grant?: (explicit-grant? : :boolean := #f)
       clause-id:            (clause-id : :fixnum := 0)
       cone-id:              (cone-id : :fixnum := 0))
  => jepa-actuation-receipt
  (jepa-duplex-dispatch-action!
    (serving-jepa-duplex-session-jepa-rt sess)
    action-proto driver-provenance actuate-thunk
    explicit-user-grant?: explicit-grant?
    clause-id: clause-id
    cone-id: cone-id))

(def (serving-jepa-resume-action! (susp : jepa-suspended-actuation)) => jepa-actuation-receipt
  (jepa-duplex-resume-approved-action! susp))

(def (serving-jepa-reject-action!
       (sess : serving-jepa-duplex-session)
       (susp : jepa-suspended-actuation)) => jepa-actuation-receipt
  (jepa-duplex-reject-suspended-action!
    (serving-jepa-duplex-session-jepa-rt sess) susp))

(def (serving-jepa-metrics-snapshot) => :list
  (cons (cons 'jepa-module-identity (.@ Jepa identity))
        (jepa-framework-metrics)))
