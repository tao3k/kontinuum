;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constants, Pure Mathematical Gates, Staged RFC-8259 JSON Wire Codec,
;;; & CLOS-MOP Exit Policy for `margin-certified-depth-exit.ss`
;;; (`std/algorithms/margin-certified-depth-exit-codec.ss`).

(declare (not safe) (block))

(import (only-in :std/encoding/json string->json JSONReadOptions)
        (only-in :std/encoding/utf8 utf8-decode)
        (only-in :std/list/walist walist)
        (only-in :clan/poo/object .o .cc)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type define-type Record String element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/codec/types
        :tao3k/kontinuum/std/codec/objects)

(export
  +MCDE-DEFAULT-LAYERS+ +MCDE-MAX-LAYERS+ +MCDE-DEFAULT-MIN-REC-LAYER+
  +MCDE-DEFAULT-LIP+ +MCDE-DEFAULT-LAYER-BYTES+ +MCDE-DEFAULT-LAYER-US+
  +MCDE-CHECK-MAX-US+ +MCDE-VSYNC-MAX-US+ +MCDE-DIGEST-MASK+ +MCDE-SEQLOCK-MAX-SPIN+
  +MCDE-STATUS-CERTIFIED-EXIT+ +MCDE-STATUS-CONTINUE-MARGIN+
  +MCDE-STATUS-BLOCKED-RECURRENT+ +MCDE-STATUS-BLOCKED-BUDGET+ +MCDE-STATUS-INVALID-LAYER+
  +MCDE-FLAG-RECURRENT-SAFE+ +MCDE-FLAG-VSYNC-OK+ +MCDE-FLAG-COLD-NOVELTY+
  mcde-margin-certified? mcde-recurrent-safe? mcde-budget-safe? mcde-verify-perturbation-adversary?
  McdeCertPacketContract make-mcde-cert-packet
  mcde-cert-wireProto. mcde-cert-wire-plan mcde-cert-wire-wire-codec
  mcde-cert-wire-encode-into! mcde-cert-wire-encode-u8
  encode-mcde-cert-into! encode-mcde-cert-u8 decode-mcde-cert-u8
  mcde-exit-policy make-mcde-policy-cache)

;; 1. Constants
(def +MCDE-DEFAULT-LAYERS+ 32)
(def +MCDE-MAX-LAYERS+ 128)
(def +MCDE-DEFAULT-MIN-REC-LAYER+ 16)
(def +MCDE-DEFAULT-LIP+ 50)
(def +MCDE-DEFAULT-LAYER-BYTES+ 65536)
(def +MCDE-DEFAULT-LAYER-US+ 45)
(def +MCDE-CHECK-MAX-US+ 40)
(def +MCDE-VSYNC-MAX-US+ 1500)
(def +MCDE-DIGEST-MASK+ #x00FFFFFFFFFFFFFF)
(def +MCDE-SEQLOCK-MAX-SPIN+ 65536)
(def +MCDE-STATUS-CERTIFIED-EXIT+ 1)
(def +MCDE-STATUS-CONTINUE-MARGIN+ 0)
(def +MCDE-STATUS-BLOCKED-RECURRENT+ -1)
(def +MCDE-STATUS-BLOCKED-BUDGET+ -2)
(def +MCDE-STATUS-INVALID-LAYER+ -3)
(def +MCDE-FLAG-RECURRENT-SAFE+ 1)
(def +MCDE-FLAG-VSYNC-OK+ 2)
(def +MCDE-FLAG-COLD-NOVELTY+ 4)

;; 2. Pure Mathematical Gates (`REQ-MCDE-1..4` + Red-Team D1/D2 Witnesses)
(def (mcde-margin-certified? (z1 : :fixnum) (z2 : :fixnum) (rem-bound : :fixnum)) => :boolean
  (and (##fx>= rem-bound 0) (##fx> (##fx- z1 z2) (##fx* 2 rem-bound))))

(def (mcde-recurrent-safe? (exit-layer : :fixnum)
                           (min-rec-layer : :fixnum)
                           (tail-rec-delta : :fixnum)) => :boolean
  (or (##fx>= exit-layer min-rec-layer) (##fx= tail-rec-delta 0)))

(def (mcde-budget-safe? (check-us : :fixnum) (slice-us : :fixnum)) => :boolean
  (and (##fx>= check-us 0) (##fx<= check-us +MCDE-CHECK-MAX-US+)
       (##fx>= slice-us 0) (##fx<= slice-us +MCDE-VSYNC-MAX-US+)))

(def (mcde-verify-perturbation-adversary? (z1 : :fixnum) (z2 : :fixnum)
                                          (rem-bound : :fixnum)
                                          (d1 : :fixnum) (d2 : :fixnum)) => :boolean
  (and (mcde-margin-certified? z1 z2 rem-bound)
       (##fx>= d1 (##fx- 0 rem-bound)) (##fx<= d1 rem-bound)
       (##fx>= d2 (##fx- 0 rem-bound)) (##fx<= d2 rem-bound)
       (##fx> (##fx+ z1 d1) (##fx+ z2 d2))))

;; 3. `Std.Codec` Staged RFC-8259 JSON Wire Codec (`0` Raw JSON Strings, `0.00 B/op`)
(define-type McdeCertPacketContract
  (.cc (Record epoch: [Integer] exit-layer: [Integer] total-layers: [Integer]
               margin: [Integer] rem-bound: [Integer] saved-layers: [Integer]
               saved-bytes: [Integer] slice-us: [Integer]
               verdict: [String] digest: [String])
       identity: 'std/mcde-cert-packet sealed: #t))

(def (make-mcde-cert-packet ep exl tl mrg rmb sl sb su vd dg)
  (let ((pkt (.o epoch: ep exit-layer: exl total-layers: tl margin: mrg rem-bound: rmb
                 saved-layers: sl saved-bytes: sb slice-us: su verdict: vd digest: dg)))
    (unless (element? McdeCertPacketContract pkt)
      (error "invalid mcde cert packet" pkt))
    pkt))

(defstaged-json-codec mcde-cert-wire
  format: 'json
  slots: ((epoch :fx) (exit-layer :fx) (total-layers :fx) (margin :fx)
          (rem-bound :fx) (saved-layers :fx) (saved-bytes :fx)
          (slice-us :fx) (verdict :str) (digest :str))
  schema:
  (lambda (slot)
    (walist (list (cons "epoch" (slot 'epoch)) (cons "exit_layer" (slot 'exit-layer))
                  (cons "total_layers" (slot 'total-layers)) (cons "margin" (slot 'margin))
                  (cons "rem_bound" (slot 'rem-bound)) (cons "saved_layers" (slot 'saved-layers))
                  (cons "saved_bytes" (slot 'saved-bytes)) (cons "slice_us" (slot 'slice-us))
                  (cons "verdict" (slot 'verdict)) (cons "digest" (slot 'digest))))))

(def (encode-mcde-cert-into! dst off ep exl tl mrg rmb sl sb su vd dg)
  (mcde-cert-wire-encode-into! dst off ep exl tl mrg rmb sl sb su vd dg))

(def (encode-mcde-cert-u8 ep exl tl mrg rmb sl sb su vd dg)
  (mcde-cert-wire-encode-u8 ep exl tl mrg rmb sl sb su vd dg))

(def %mcde-json-opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (decode-mcde-cert-u8 (buf : :u8vector)
                          (start : :fixnum := 0) (end : :fixnum := (u8vector-length buf)))
  (let* ((sub (if (and (fx= start 0) (fx= end (u8vector-length buf)))
                buf (subu8vector buf start end)))
         (ht  (string->json (utf8-decode sub) %mcde-json-opts)))
    (make-mcde-cert-packet
      (hash-ref ht "epoch") (hash-ref ht "exit_layer")
      (hash-ref ht "total_layers") (hash-ref ht "margin")
      (hash-ref ht "rem_bound") (hash-ref ht "saved_layers")
      (hash-ref ht "saved_bytes") (hash-ref ht "slice_us")
      (hash-ref ht "verdict") (hash-ref ht "digest"))))

;; 4. `Std.Protocols` CLOS-MOP Exit Policy & Cached Dispatcher
(.defgeneric mcde-exit-policy (regime exit-layer flags-mask))

(defmethod/tracked (mcde-exit-policy (r (prototype ServingRegimeBase.)) exit-layer flags)
  (let ((rec-ok?   (not (##fx= (##fxand flags +MCDE-FLAG-RECURRENT-SAFE+) 0)))
        (vsync-ok? (not (##fx= (##fxand flags +MCDE-FLAG-VSYNC-OK+) 0))))
    (cond
      ((not vsync-ok?) 'fallback-vsync-guard)
      ((not rec-ok?)   'hold-until-recurrent-sync)
      ((##fx< exit-layer +MCDE-DEFAULT-LAYERS+) 'admit-certified-early-exit)
      (else 'admit-full-depth-exact))))

(defmethod/tracked (mcde-exit-policy (r (prototype ColdNoveltyServingRegime.)) exit-layer flags)
  (let ((rec-ok?   (not (##fx= (##fxand flags +MCDE-FLAG-RECURRENT-SAFE+) 0)))
        (vsync-ok? (not (##fx= (##fxand flags +MCDE-FLAG-VSYNC-OK+) 0))))
    (cond
      ((not vsync-ok?) 'reject-cold-vsync-overrun)
      ((not rec-ok?)   'continue-recurrent-barrier)
      ((##fx< exit-layer +MCDE-DEFAULT-LAYERS+) 'admit-cold-novelty-early-exit)
      (else 'admit-cold-full-depth))))

(defmethod/tracked (mcde-exit-policy (r (prototype EpistemicServingRegime.)) exit-layer flags)
  (let ((rec-ok?   (not (##fx= (##fxand flags +MCDE-FLAG-RECURRENT-SAFE+) 0)))
        (vsync-ok? (not (##fx= (##fxand flags +MCDE-FLAG-VSYNC-OK+) 0))))
    (if (and rec-ok? vsync-ok? (##fx< exit-layer +MCDE-DEFAULT-LAYERS+))
      'admit-slc-early-exit 'continue-verified-depth)))

(def (make-mcde-policy-cache)
  (clos-gen-cache-create
    'mcde-exit-policy
    (lambda (_gf _epoch)
      (lambda (regime exit-layer flags)
        (let ((rec-ok?   (not (##fx= (##fxand flags +MCDE-FLAG-RECURRENT-SAFE+) 0)))
              (vsync-ok? (not (##fx= (##fxand flags +MCDE-FLAG-VSYNC-OK+) 0))))
          (cond
            ((eq? regime ColdNoveltyServingRegime.)
             (cond ((not vsync-ok?) 'reject-cold-vsync-overrun)
                   ((not rec-ok?) 'continue-recurrent-barrier)
                   ((##fx< exit-layer +MCDE-DEFAULT-LAYERS+) 'admit-cold-novelty-early-exit)
                   (else 'admit-cold-full-depth)))
            ((eq? regime EpistemicServingRegime.)
             (if (and rec-ok? vsync-ok? (##fx< exit-layer +MCDE-DEFAULT-LAYERS+))
               'admit-slc-early-exit 'continue-verified-depth))
            ((not vsync-ok?) 'fallback-vsync-guard)
            ((not rec-ok?) 'hold-until-recurrent-sync)
            ((##fx< exit-layer +MCDE-DEFAULT-LAYERS+) 'admit-certified-early-exit)
            (else 'admit-full-depth-exact)))))))
