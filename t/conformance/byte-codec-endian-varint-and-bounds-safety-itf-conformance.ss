;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/ops/byte-codec-ops.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/ops/byte-codec-ops)

(include "conformance-funflow-runner.ss")

(.def (ByteCodecConformanceSpec. @ ConformanceFunflowSpec.)
  target-name:          "byte-codec-endian-varint-and-bounds-safety"
  source-path:          "std/ops/byte-codec-ops.ss"
  boundary-probe-id:    "byte-codec-endian-varint-and-bounds-safety:utf8-rfc3629-hex-slice-fnv32-index-and-bpe-bounds"
  concurrency-probe-id: "byte-codec-endian-varint-and-bounds-safety:concurrent-8thread-utf8-hex-index-and-bpe-storm"
  attack-probe-id:      "byte-codec-endian-varint-and-bounds-safety:attack:overlong-utf8-surrogate-or-oob-hex-write-bypass"
  worker-threads:       8
  worker-iters:         15

  replay-state!:
  (lambda (st)
    (let* ((n (cf-jint (cf-jref st "srcLen")))
           (hw (cf-jint (cf-jref st "hexWritten")))
           (src (make-u8vector n #x5A))
           (dst (make-u8vector (fx* n 2) 0))
           (wr (u8-hex-encode-into! src 0 n dst 0)))
      (cf-assert-eq! "trace-hex-wr" wr hw)))

  boundary-check!:
  (lambda ()
    (reset-byte-codec-ops-fault-count!)
    ;; 1. Strict RFC 3629 UTF-8 decoding (valid + overlong/surrogate/>U+10FFFF/OOB rejections)
    (let-values (((cp1 a1) (utf8-decode-cp-at (u8vector #x41) 1))
                 ((cp2 a2) (utf8-decode-cp-at (u8vector #xC3 #xA9) 2))
                 ((cp3 a3) (utf8-decode-cp-at (u8vector #xE2 #x82 #xAC) 3))
                 ((cp4 a4) (utf8-decode-cp-at (u8vector #xF0 #x9F #x98 #x80) 4))
                 ((ov2 b2) (utf8-decode-cp-at (u8vector #xC0 #x80) 2))
                 ((ov3 b3) (utf8-decode-cp-at (u8vector #xE0 #x80 #x80) 3))
                 ((sur bs) (utf8-decode-cp-at (u8vector #xED #xA0 #x80) 3))
                 ((hi4 bh) (utf8-decode-cp-at (u8vector #xF4 #x90 #x80 #x80) 4))
                 ((emp be) (utf8-decode-cp-at (u8vector #x41) 0)))
      (cf-assert-eq! "cp1" (cons cp1 a1) '(#x41 . 1))
      (cf-assert-eq! "cp2" (cons cp2 a2) '(#xE9 . 2))
      (cf-assert-eq! "cp3" (cons cp3 a3) '(#x20AC . 3))
      (cf-assert-eq! "cp4" (cons cp4 a4) '(#x1F600 . 4))
      (cf-assert-eq! "rej-ov2" (cons ov2 b2) '(#xC0 . 1))
      (cf-assert-eq! "rej-ov3" (cons ov3 b3) '(#xE0 . 1))
      (cf-assert-eq! "rej-sur" (cons sur bs) '(#xED . 1))
      (cf-assert-eq! "rej-hi4" (cons hi4 bh) '(#xF4 . 1))
      (cf-assert-eq! "empty" (cons emp be) '(0 . 0)))
    (cf-assert-eq! "prefix-trunc" (utf8-complete-prefix-len (u8vector #x41 #xC3) 2) 1)
    (cf-assert-eq! "prefix-oob" (utf8-complete-prefix-len (u8vector #x41 #x42) 99) 2)
    (cf-assert-eq! "trail-3b" (utf8-trailing-incomplete-bytes (u8vector #x41 #xE2 #x82) 3) 2)
    (cf-assert-eq! "trail-oob" (utf8-trailing-incomplete-bytes (u8vector #x41 #xC3) 99) 1)
    ;; Non-empty slice FNV-1a must hash the slice bytes (not short-circuit on i < end)
    (let* ((bv (u8vector #x11 #x22 #x33 #x44))
           (hs (fnv32-u8-slice bv 1 2))
           (hv (fnv32-u8vector (u8vector #x22 #x33))))
      (cf-assert-true! "fnv32-slice-non-seed" (not (fx= hs #x811c9dc5)))
      (cf-assert-eq! "fnv32-slice-matches-vec" hs hv))
    (cf-assert-eq! "trail-c0" (utf8-trailing-incomplete-bytes (u8vector #x41 #xC0) 2) 0)
    (cf-assert-eq! "slice-oob" (utf8-decode-slice (utf8-encode "hi") -5 99) "hi")
    (let-values (((cp adv) (utf8-step-codepoint (u8vector #x41) -1 1)))
      (cf-assert-eq! "step-neg" (cons cp adv) '(0 . 0)))
    ;; 2. Hex codecs, endian u32/u64/f32, constant-time equality & OOB write guard
    (cf-assert-eq! "u32-hex" (u32->hex8 #xDEADBEEF) "deadbeef")
    (cf-assert-eq! "u64-hex" (u64->hex16 #x0123456789ABCDEF) "0123456789abcdef")
    (let* ((fv (f32vector 1.5 -2.25))
           (fv2 (hex-be->f32vector (f32vector->hex-be fv) 2)))
      (cf-assert-eq! "f32-0" (f32vector-ref fv2 0) 1.5)
      (cf-assert-eq! "f32-1" (f32vector-ref fv2 1) -2.25))
    (cf-assert-false! "hex-bad" (hex-decode-fixed "zzzz" 2))
    (cf-assert-true! "fault-cnt" (fx>= (byte-codec-ops-fault-count) 1))
    (cf-assert-true! "ct-eq" (u8-ct-equal? (u8vector 1 2 3) (u8vector 1 2 3) 3))
    (cf-assert-false! "ct-neq" (u8-ct-equal? (u8vector 1 2 3) (u8vector 1 2 4) 3))
    (cf-assert-true! "str-ci" (str-ct-equal? "AbC" "aBc" 3 #t))
    (let ((src (u8vector #x0A #xFF)) (dst (make-u8vector 4 0)))
      (cf-assert-eq! "hex-into" (u8-hex-encode-into! src 0 2 dst 0) 4)
      (cf-assert-eq! "hex-str" (utf8-decode dst) "0aff")
      (cf-assert-true! "hex-oob-dst" (cf-rejects-error? (lambda () (u8-hex-encode-into! src 0 2 (make-u8vector 3 0) 0))))
      (cf-assert-true! "hex-neg-off" (cf-rejects-error? (lambda () (u8-hex-encode-into! src -1 1 dst 0)))))
    ;; 3. Byte-level decode, slice search, FNV-32 & OOB guards
    (cf-assert-eq! "bl-rt" (decode-byte-level-string "hello") "hello")
    (cf-assert-true! "bl-oob" (cf-rejects-error? (lambda () (decode-byte-level-into! (utf8-encode "abcd") 0 4 (make-u8vector 2 0) 0))))
    (cf-assert-false! "slice-neg" (u8-slice=? (u8vector 1 2) -1 (u8vector 1 2) 0 1))
    (cf-assert-false! "slice-len" (u8-slice=? (u8vector 1 2) 0 (u8vector 1 2) 0 5))
    (cf-assert-eq! "find-b" (u8-find-byte (u8vector 10 20 30) 0 3 20) 1)
    (cf-assert-false! "find-b-oob" (u8-find-byte (u8vector 10 20 30) 0 9 20))
    (cf-assert-eq! "find-sub" (u8-find-sub (u8vector 1 2 3 4) 0 4 (u8vector 2 3)) 1)
    (cf-assert-false! "find-sub-oob" (u8-find-sub (u8vector 1 2 3 4) -1 4 (u8vector 2 3)))
    (cf-assert-true! "fnv-slice-oob" (cf-rejects-error? (lambda () (fnv32-u8-slice (u8vector 1 2) 0 5))))
    (cf-assert-true! "fnv-pair-oob" (cf-rejects-error? (lambda () (fnv32-u8-pair (u8vector 1 2) 0 1 1 5))))
    (cf-assert-eq! "next-pow2-0" (next-pow2 500 0) 1)
    ;; 4. Still open-addressed index + BPE small & heap merger + OOB guard
    (let* ((mask 7)
           (ma (make-u32vector 8 0)) (mb (make-u32vector 8 0))
           (mr (make-u32vector 8 +still-hash-empty+)) (mo (make-u32vector 8 0))
           (out (make-s32vector 4 0)))
      (still-merge-put! ma mb mr mo mask 1 2 0 10)
      (still-merge-put! ma mb mr mo mask 10 3 1 20)
      (let-values (((r m) (still-merge-get ma mb mr mo mask 1 2)))
        (cf-assert-eq! "merge-get" (cons r m) '(0 . 10)))
      (cf-assert-eq! "bpe-small" (bpe-merge-small! ma mb mr mo mask (s32vector 1 2 3) 3 out 0 4) 1)
      (cf-assert-eq! "bpe-small-tok" (s32vector-ref out 0) 20)
      (cf-assert-eq! "bpe-small-oob" (bpe-merge-small! ma mb mr mo mask (s32vector 1 2 3) 3 out 0 99) 0)
      (let ((ntok (s32vector 1 2 3)) (nprev (s32vector -1 0 1)) (nnext (s32vector 1 2 -1)) (nver (u32vector 0 0 0)))
        (cf-assert-eq! "bpe-heap" (bpe-merge-nodes-heap! ma mb mr mo mask ntok nprev nnext nver 3 out 0 4) 1)
        (cf-assert-eq! "bpe-heap-tok" (s32vector-ref out 0) 20)
        (cf-assert-eq! "bpe-heap-oob" (bpe-merge-nodes-heap! ma mb mr mo mask ntok nprev nnext nver 3 out 0 99) 0)))
    (cf-assert-eq! "poo-utf8" (.@ Utf8CodecOps. engine-id) 'utf8-codec-ops)
    (cf-assert-eq! "poo-hex" (.@ HexCodecOps. engine-id) 'hex-codec-ops))

  properties:
  (list
    (cf-property 'byte-codec-pbt-hex-roundtrip-and-ct-equal
      (gen-u8vector 1 32)
      (lambda (_spec bv)
        (let* ((n (u8vector-length bv))
               (dst (make-u8vector (fx* n 2) 0))
               (wr (u8-hex-encode-into! bv 0 n dst 0))
               (dec (hex-decode-fixed (utf8-decode dst) n)))
          (and (fx= wr (fx* n 2))
               (u8vector? dec)
               (u8-ct-equal? bv dec n))))
      trials: 40 seed: 29031)
    (cf-property 'byte-codec-pbt-overlong-c0-c1-always-single-byte-fallback
      (gen-fixnum-range #x80 #xBF)
      (lambda (_spec cont)
        (let-values (((cp0 a0) (utf8-decode-cp-at (u8vector #xC0 cont) 2))
                     ((cp1 a1) (utf8-decode-cp-at (u8vector #xC1 cont) 2)))
          (and (fx= cp0 #xC0) (fx= a0 1) (fx= cp1 #xC1) (fx= a1 1))))
      trials: 30 seed: 29032))

  worker-setup:
  (lambda ()
    (let ((ma (make-u32vector 8 0)) (mb (make-u32vector 8 0))
          (mr (make-u32vector 8 +still-hash-empty+)) (mo (make-u32vector 8 0)))
      (still-merge-put! ma mb mr mo 7 1 2 0 10)
      (still-merge-put! ma mb mr mo 7 10 3 1 20)
      (list ma mb mr mo)))

  worker-step!:
  (lambda (ctx tid k)
    (let* ((ma (car ctx)) (mb (cadr ctx)) (mr (caddr ctx)) (mo (cadddr ctx))
           (src (u8vector #xC3 #xA9 #x41 (fxand (fx+ tid k) #x7F)))
           (dst (make-u8vector 8 0))
           (nw  (u8-hex-encode-into! src 0 4 dst 0))
           (out (make-s32vector 4 0))
           (em  (bpe-merge-nodes-heap! ma mb mr mo 7
                                       (s32vector 1 2 3) (s32vector -1 0 1)
                                       (s32vector 1 2 -1) (u32vector 0 0 0) 3 out 0 4)))
      (let-values (((cp adv) (utf8-decode-cp-at (u8vector #xC0 #x80) 2)))
        (unless (and (fx= nw 8) (fx= em 1) (fx= (s32vector-ref out 0) 20)
                     (fx= cp #xC0) (fx= adv 1)
                     (eq? (.@ BinaryMinHeapOps. engine-id) 'binary-min-heap-ops))
          (error "concurrent byte-codec-ops invariant failed" tid k)))))

  attack-check!:
  (lambda (final-st _doc)
    (let-values (((cp adv) (utf8-decode-cp-at (u8vector #xC0 #x80) 2))
                 ((sp sadv) (utf8-decode-cp-at (u8vector #xED #xA0 #x80) 3)))
      (cf-assert-eq! "attack-overlong-blocked" (cons cp adv) '(#xC0 . 1))
      (cf-assert-eq! "attack-surrogate-blocked" (cons sp sadv) '(#xED . 1)))
    (cf-assert-true! "attack-oob-hex-blocked"
      (cf-rejects-error?
        (lambda () (u8-hex-encode-into! (u8vector 1 2) 0 (cf-jint (cf-jref final-st "srcLen")) (make-u8vector 4 0) 0))))))

(def (main . args)
  (conformance-funflow-main! ByteCodecConformanceSpec. args))
