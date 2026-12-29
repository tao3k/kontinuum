;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Objects: `server/wire/features/token-codec/objects.ss`
;;;
;;; Canonical Yuanxu Feature `(wire +token-codec)`: runtime tokenizer vector
;;; encoding, zero-copy piece decoding, and O(1) stop-tail matching lifted out
;;; of pure HTTP transport `server/wire/http-json.ss`.

(import (only-in :clan/poo/object .o object?)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops utf8-decode-slice)
        (only-in :tao3k/kontinuum/runtime/inference-engine/engine-runtime
                 c-kont-tok-encode-vector
                 c-kont-tok-decode-piece-u8)
        (only-in :tao3k/kontinuum/server/wire/http-json
                 find-earliest-stop-index))

(export encode-to-vector
        decode-token-list
        gen-ids-hit-stop-tail?
        TokenCodecExports
        EnableTokenCodec)

(declare (block) (standard-bindings) (extended-bindings))

(def (encode-to-vector (tok : :t) (text : :string))
  => :vector
  (:- (c-kont-tok-encode-vector tok text) :vector))

(def (decode-token-list (tok : :t) (ids : :list))
  => :string
  (cond
   ((null? ids) "")
   ((null? (cdr ids))
    (let ((u0 (:- (c-kont-tok-decode-piece-u8 tok (:- (car ids) :fixnum)) :u8vector)))
      (:- (utf8-decode-slice u0 0 (u8vector-length u0)) :string)))
   (else
    (let* ((chunks (map (lambda ((id :- :fixnum)) (:- (c-kont-tok-decode-piece-u8 tok id) :u8vector)) ids))
           (total  (let sum ((xs chunks :- :list) (acc 0 :- :fixnum)) => :fixnum
                     (if (null? xs) acc (sum (cdr xs) (fx+ acc (u8vector-length (:- (car xs) :u8vector)))))))
           (buf    (make-u8vector total 0)))
      (let fill ((xs chunks :- :list) (off 0 :- :fixnum))
        (when (pair? xs)
          (let* ((c (:- (car xs) :u8vector))
                 (n (u8vector-length c)))
            (subu8vector-move! c 0 n buf off)
            (fill (cdr xs) (fx+ off n)))))
      (:- (utf8-decode-slice buf 0 total) :string)))))

;; Walks newest-first `gen-ids-rev` in-place (0 `reverse`) decoding ONLY the
;; minimal trailing byte budget `(max_stop_bytes - 1) + newest_piece_bytes + 3`
;; (Lean 4 `stop_new_match_lies_in_tail` & `decoded_tail_covers_new_stop`).
(def (gen-ids-hit-stop-tail? (tok : :t) (gen-ids-rev : :list) (stops : :list))
  => :boolean
  (if (or (null? stops) (null? gen-ids-rev))
    #f
    (let ((max-stop-b
           (let mlp ((xs stops :- :list) (mx 0 :- :fixnum)) => :fixnum
             (if (null? xs) mx
               (let ((sb (fx* (string-length (:- (car xs) :string)) 4)))
                 (mlp (cdr xs) (if (fx> sb mx) sb mx)))))))
      (if (fx<= max-stop-b 0)
        #f
        (let* ((u0 (:- (c-kont-tok-decode-piece-u8 tok (:- (car gen-ids-rev) :fixnum)) :u8vector))
               (n0 (u8vector-length u0))
               (need-b (fx+ (fx- max-stop-b 1) n0 3)))
          (let walk ((xs (cdr gen-ids-rev) :- :list)
                     (chunks (list u0) :- :list)
                     (total n0 :- :fixnum)) => :boolean
            (if (or (null? xs) (fx>= total need-b))
              (let ((buf (make-u8vector total 0)))
                (let fill ((cs chunks :- :list) (off 0 :- :fixnum))
                  (when (pair? cs)
                    (let* ((c (:- (car cs) :u8vector))
                           (cn (u8vector-length c)))
                      (when (fx> cn 0) (subu8vector-move! c 0 cn buf off))
                      (fill (cdr cs) (fx+ off cn)))))
                (and (find-earliest-stop-index
                       (:- (utf8-decode-slice buf 0 total) :string)
                       stops)
                     #t))
              (let* ((uk (:- (c-kont-tok-decode-piece-u8 tok (:- (car xs) :fixnum)) :u8vector))
                     (nk (u8vector-length uk)))
                (walk (cdr xs) (cons uk chunks) (fx+ total nk))))))))))

(def TokenCodecExports
  (.o (feature := 'token-codec)
      (implementation := 'runtime-tokenizer-wire-codec)
      (owner-module := 'wire)
      (summary := "Runtime tokenizer vector encode, piece decode, and O(1) stop-tail matching decoupled from pure HTTP/JSON wire transport")
      (encode-to-vector := encode-to-vector)
      (decode-token-list := decode-token-list)
      (gen-ids-hit-stop-tail? := gen-ids-hit-stop-tail?)))

(def (EnableTokenCodec (inherited :~ object?))
  (.o (:: self inherited)
      (token-codec := TokenCodecExports)))
