;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Extensible POO & `:clan/poo/mop` Staged Wire Codec Library
;;; (`std/codec/objects.ss`, ADR-0202 Wave-15).
;;;
;;; Re-exports `StagedJsonCodecBase.`, `defstaged-json-codec`, `staged-json-plan`,
;;; and provides:
;;;   - `StagedJsonCodecClass` (construction-time fail-closed `.new/checked`)
;;;   - CLOS `.defgeneric encode-wire-frame (format codec dst off vals)`
;;;   - CLOS extension on `lower-protocol` for `(target (eql 'wire-plan))`!
;;;
;;; Strictly ZERO C/FFI imports.

(import (only-in :clan/poo/object .call)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype-instance?)
        :tao3k/kontinuum/std/protocols/objects
        "types.ss"
        "staged-json.ss"
        "syntax.ss")

(export
  (import: "types.ss")
  (import: "staged-json.ss")
  (import: "syntax.ss")
  StagedJsonCodecClass
  encode-wire-frame
  encode-wire-frame$clos-generic)

(def StagedJsonCodecClass
  (make-checked-protocol-class StagedJsonCodecBase. StagedCodecContract))

;; Extend `Std.Protocols`'s `lower-protocol` CLOS generic cleanly from `Std.Codec`!
(.defmethod (lower-protocol (target (eql 'wire-plan))
                            (proto (prototype StagedJsonCodecBase.)))
  (.call proto .lowered))

;; Multi-argument CLOS generic for extensible wire-frame encoding across formats!
(.defgeneric encode-wire-frame (format codec dst off vals))

(.defmethod (encode-wire-frame (format (eql 'json))
                               (codec (prototype StagedJsonCodecBase.))
                               dst off vals)
  (let ((w (StagedWireCodec (.call codec .lowered))))
    (using (w :- StagedWireCodec)
      (w.encode-into dst off vals))))

(.defmethod (encode-wire-frame (format (eql 'sse))
                               (codec (prototype StagedJsonCodecBase.))
                               dst off vals)
  (let ((w (StagedWireCodec (.call codec .lowered))))
    (using (w :- StagedWireCodec)
      (w.encode-into dst off vals))))
