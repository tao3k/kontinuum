;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; `Std.Codec` 8-Slot RFC-8259 Staged JSON Wire Codec & Packet Contract for
;;; Confluent Graph-IR Diff Morphism (`std/algorithms/graph-diff-morphism-codec.ss`).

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
  GraphDiffWavePacketContract
  make-graph-diff-wave-packet
  graph-diff-wave-wireProto.
  graph-diff-wave-wire-plan
  graph-diff-wave-wire-wire-codec
  graph-diff-wave-wire-encode-into!
  graph-diff-wave-wire-encode-u8
  encode-graph-diff-wave-into!
  encode-graph-diff-wave-u8
  decode-graph-diff-wave-u8)

(define-type GraphDiffWavePacketContract
  (.cc (Record wave-id: [String] proof-hex: [String] mode: [String]
               graph-epoch: [Integer] batch-ops: [Integer]
               tokens-collapsed: [Integer] retry-streak: [Integer] cone-mask: [Integer])
       identity: 'std/graph-diff-wave-packet sealed: #t))

(def (make-graph-diff-wave-packet in-wave-id in-proof-hex in-mode in-graph-epoch
                                  in-batch-ops in-tokens-collapsed in-retry-streak in-cone-mask)
  (let ((pkt (.o wave-id: in-wave-id proof-hex: in-proof-hex mode: in-mode
                 graph-epoch: in-graph-epoch batch-ops: in-batch-ops
                 tokens-collapsed: in-tokens-collapsed retry-streak: in-retry-streak
                 cone-mask: in-cone-mask)))
    (unless (element? GraphDiffWavePacketContract pkt)
      (error "graph-diff-wave-packet contract violation" pkt))
    pkt))

(defstaged-json-codec graph-diff-wave-wire
  format: 'json
  slots: ((wave-id :str) (proof-hex :str) (mode :str) (graph-epoch :fx)
          (batch-ops :fx) (tokens-collapsed :fx) (retry-streak :fx) (cone-mask :fx))
  schema:
    (lambda (slot)
      (walist
        (list (cons "wave_id" (slot 'wave-id))
              (cons "proof_hex" (slot 'proof-hex))
              (cons "mode" (slot 'mode))
              (cons "graph_epoch" (slot 'graph-epoch))
              (cons "batch_ops" (slot 'batch-ops))
              (cons "tokens_collapsed" (slot 'tokens-collapsed))
              (cons "retry_streak" (slot 'retry-streak))
              (cons "cone_mask" (slot 'cone-mask))))))

(def (encode-graph-diff-wave-into! (dst : :u8vector) (off : :fixnum)
                                   wave-id proof-hex mode graph-epoch
                                   batch-ops tokens-collapsed retry-streak cone-mask) => :fixnum
  (graph-diff-wave-wire-encode-into!
    dst off wave-id proof-hex mode graph-epoch
    batch-ops tokens-collapsed retry-streak cone-mask))

(def (encode-graph-diff-wave-u8 wave-id proof-hex mode graph-epoch
                                batch-ops tokens-collapsed retry-streak cone-mask) => :u8vector
  (graph-diff-wave-wire-encode-u8
    wave-id proof-hex mode graph-epoch
    batch-ops tokens-collapsed retry-streak cone-mask))

(def %gdm-json-read-opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (decode-graph-diff-wave-u8 (buf : :u8vector))
  (let ((ht (string->json (utf8-decode buf) %gdm-json-read-opts)))
    (unless (hash-table? ht) (error "graph-diff wave wire payload is not a JSON object" buf))
    (make-graph-diff-wave-packet
      (hash-get ht "wave_id") (hash-get ht "proof_hex") (hash-get ht "mode")
      (hash-get ht "graph_epoch") (hash-get ht "batch_ops")
      (hash-get ht "tokens_collapsed") (hash-get ht "retry_streak") (hash-get ht "cone_mask"))))
