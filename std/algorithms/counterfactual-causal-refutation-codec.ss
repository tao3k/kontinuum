;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; `Std.Codec` 8-Slot Staged RFC-8259 JSON Wire Codec for
;;; `std/algorithms/counterfactual-causal-refutation.ss` (Vyzo 26.02 split).

(declare (not safe) (block))

(import (only-in :std/encoding/json string->json JSONReadOptions)
        (only-in :std/encoding/utf8 utf8-decode)
        (only-in :std/list/walist walist)
        (only-in :clan/poo/object .o .cc)
        (only-in :clan/poo/type define-type Record String element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/codec/types
        :tao3k/kontinuum/std/codec/objects)

(export
  CccrRefutationPacketContract
  make-cccr-refutation-packet
  cccr-refutation-wireProto.
  cccr-refutation-wire-plan
  cccr-refutation-wire-wire-codec
  cccr-refutation-wire-encode-into!
  cccr-refutation-wire-encode-u8
  encode-cccr-refutation-into!
  encode-cccr-refutation-u8
  decode-cccr-refutation-u8)

(define-type CccrRefutationPacketContract
  (.cc (Record motif-id: [Integer] cone-mask: [Integer] verdict: [String]
               witness-hex: [String] epoch: [Integer] forbidden-count: [Integer]
               remaining-doomed: [Integer] avoided-build-us: [Integer])
       identity: 'std/cccr-refutation-packet
       sealed: #t))

(def (make-cccr-refutation-packet in-motif-id in-cone-mask in-verdict in-witness-hex
                                  in-epoch in-forbidden-count in-remaining-doomed in-avoided-us)
  (let ((pkt (.o motif-id: in-motif-id cone-mask: in-cone-mask
                 verdict: (if (symbol? in-verdict) (symbol->string in-verdict) in-verdict)
                 witness-hex: in-witness-hex epoch: in-epoch
                 forbidden-count: in-forbidden-count
                 remaining-doomed: in-remaining-doomed
                 avoided-build-us: in-avoided-us)))
    (unless (element? CccrRefutationPacketContract pkt)
      (error "cccr refutation packet failed sealed contract" pkt))
    pkt))

(defstaged-json-codec cccr-refutation-wire
  format: 'json
  slots: ((motif-id :fx) (cone-mask :fx) (verdict :str) (witness-hex :str)
          (epoch :fx) (forbidden-count :fx) (remaining-doomed :fx) (avoided-build-us :fx))
  schema:
  (lambda (slot)
    (walist
      (list (cons "motif_id"         (slot 'motif-id))
            (cons "cone_mask"        (slot 'cone-mask))
            (cons "verdict"          (slot 'verdict))
            (cons "witness_hex"      (slot 'witness-hex))
            (cons "epoch"            (slot 'epoch))
            (cons "forbidden_count"  (slot 'forbidden-count))
            (cons "remaining_doomed" (slot 'remaining-doomed))
            (cons "avoided_build_us" (slot 'avoided-build-us))))))

(def (encode-cccr-refutation-into! dst off motif-id cone-mask verdict witness-hex
                                   epoch forbidden-count remaining-doomed avoided-build-us)
  (cccr-refutation-wire-encode-into!
    dst off motif-id cone-mask
    (if (symbol? verdict) (symbol->string verdict) verdict)
    witness-hex epoch forbidden-count remaining-doomed avoided-build-us))

(def (encode-cccr-refutation-u8 motif-id cone-mask verdict witness-hex
                                epoch forbidden-count remaining-doomed avoided-build-us)
  (cccr-refutation-wire-encode-u8
    motif-id cone-mask
    (if (symbol? verdict) (symbol->string verdict) verdict)
    witness-hex epoch forbidden-count remaining-doomed avoided-build-us))

(def %cccr-json-opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (decode-cccr-refutation-u8 (buf : :u8vector)
                                (start : :fixnum := 0)
                                (end : :fixnum := (u8vector-length buf)))
  (let* ((sub (if (and (fx= start 0) (fx= end (u8vector-length buf)))
                buf
                (subu8vector buf start end)))
         (ht  (string->json (utf8-decode sub) %cccr-json-opts)))
    (make-cccr-refutation-packet
      (hash-ref ht "motif_id")
      (hash-ref ht "cone_mask")
      (hash-ref ht "verdict")
      (hash-ref ht "witness_hex")
      (hash-ref ht "epoch")
      (hash-ref ht "forbidden_count")
      (hash-ref ht "remaining_doomed")
      (hash-ref ht "avoided_build_us"))))
