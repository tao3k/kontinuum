;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF + Attack-Replay + Boundary + 8-Thread Concurrency Oracle
;;; binding `dev/proofs/quint/binary_cursor_gguf_and_tape_safety_spec.qnt` to
;;; REAL `std/ops/binary-cursor-ops.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        :tao3k/kontinuum/std/ops/binary-cursor-ops)

(include "itf-harness.ss")

(def (itf-int x) (jint x))
(def (jstr st key) (let ((v (jref st key))) (if (string? v) v "")))

(def (raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

;; Build a synthetic valid GGUF v3 buffer with 2 KV entries:
;;   1. key="arch"  vtype=8 (string) val="llama"
;;   2. key="heads" vtype=4 (uint32) val=32
;;   3. key="arr"   vtype=9 (array of uint32, len=2) val=[7, 9]
(def (make-sample-gguf-v3)
  (let ((buf (make-u8vector 128 0)))
    ;; Header (24 bytes): magic, version=3, tensor_count=1, kv_count=3
    (u8-put-u32-le! buf 0 +gguf-magic+)
    (u8-put-u32-le! buf 4 3)
    (u8-put-u64-le! buf 8 1)
    (u8-put-u64-le! buf 16 3)
    (let ((p 24))
      ;; KV 0: "arch" -> string "llama"
      (u8-put-u64-le! buf p 4)
      (set! p (u8-put-ascii! buf (fx+ p 8) "arch"))
      (u8-put-u32-le! buf p 8)
      (set! p (fx+ p 4))
      (u8-put-u64-le! buf p 5)
      (set! p (u8-put-ascii! buf (fx+ p 8) "llama"))
      ;; KV 1: "heads" -> u32 32
      (u8-put-u64-le! buf p 5)
      (set! p (u8-put-ascii! buf (fx+ p 8) "heads"))
      (u8-put-u32-le! buf p 4)
      (set! p (fx+ p 4))
      (u8-put-u32-le! buf p 32)
      (set! p (fx+ p 4))
      ;; KV 2: "arr" -> array(u32, 2) [7, 9]
      (u8-put-u64-le! buf p 3)
      (set! p (u8-put-ascii! buf (fx+ p 8) "arr"))
      (u8-put-u32-le! buf p 9)
      (set! p (fx+ p 4))
      (u8-put-u32-le! buf p 4)
      (u8-put-u64-le! buf (fx+ p 4) 2)
      (u8-put-u32-le! buf (fx+ p 12) 7)
      (u8-put-u32-le! buf (fx+ p 16) 9)
      (set! p (fx+ p 20))
      (values buf p))))

(def (replay-one-itf-trace! path)
  (let* ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (run-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (assert-true! 'non-empty-states (and (list? states) (pair? states)))
        (for-each
          (lambda (st)
            (let* ((nrecs (itf-int (jref st "tapeRecords")))
                   (unsafe? (eq? (jref st "unsafeWrite") #t))
                   (tape (make-u8vector (fx* nrecs +gpu-dispatch-record-bytes+) 0)))
              (assert-eq! 'itf-not-unsafe unsafe? #f)
              (pack-gpu-dispatch-256b! tape 0 1 42 8 1 1 64 1 1
                                       (list (list 0 101 0) (list 1 202 64))
                                       (list (list 0 77) (list 1 (u32->u8v-le 99))))
              (assert-eq! 'itf-pack-kind (u8-ref-u32-le tape 0) 1)
              (assert-eq! 'itf-pack-pso  (u8-ref-u32-le tape 4) 42)
              (assert-eq! 'itf-pack-nbuf (u8vector-ref tape 40) 2)
              (assert-eq! 'itf-pack-nimm (u8vector-ref tape 41) 2)))
          states)))))

(def (run-boundary-probes!)
  ;; 1. LE/BE scalar packing, MOP generics, ASCII/C-str bounds
  (let ((b (make-u8vector 32 0)))
    (u8-put-u16-le! b 0 #x1234)
    (u8-put-u32-le! b 2 #x12345678)
    (u8-put-u64-le! b 6 #x0102030405060708)
    (u8-put-s32-le! b 14 -42)
    (u8-put-f32-le! b 18 3.5)
    (u8-put-f64-le! b 22 6.25)
    (assert-eq! 'le-u16 (cursor-read-u16 BinaryCursorOps. b 0) #x1234)
    (assert-eq! 'le-u32 (cursor-read-u32 BinaryCursorOps. b 2) #x12345678)
    (assert-eq! 'le-u64 (cursor-read-u64 BinaryCursorOps. b 6) #x0102030405060708)
    (assert-eq! 'le-s32 (u8-ref-s32-le b 14) -42)
    (assert-eq! 'le-f32 (cursor-read-f32 BinaryCursorOps. b 18) 3.5)
    (assert-eq! 'le-f64 (u8-ref-f64-le b 22) 6.25)
    (u8-put-u16-be! b 0 #x1234)
    (u8-put-u32-be! b 2 #x12345678)
    (u8-put-u64-be! b 6 #x0102030405060708)
    (assert-eq! 'be-u16 (cursor-read-u16 BigEndianCursorOps. b 0) #x1234)
    (assert-eq! 'be-u32 (cursor-read-u32 BigEndianCursorOps. b 2) #x12345678)
    (assert-eq! 'be-u64 (cursor-read-u64 BigEndianCursorOps. b 6) #x0102030405060708))
  ;; ASCII & C-string hardened bounds
  (let ((a (ascii-string->u8 "hello\x0;world")))
    (assert-eq! 'cstr-ok (u8-read-cstr a 0 11) "hello")
    (assert-eq! 'cstr-neg-off (u8-read-cstr a -1 4) "")
    (assert-eq! 'cstr-oob-off (u8-read-cstr a 99 4) "")
    (assert-eq! 'cstr-neg-len (u8-read-cstr a 0 -3) "")
    (assert-true! 'put-ascii-oob-rejects
                  (raises? (lambda () (u8-put-ascii! (make-u8vector 3 0) 1 "abcd"))))
    (assert-true! 'put-ascii-neg-rejects
                  (raises? (lambda () (u8-put-ascii! (make-u8vector 4 0) -1 "ab")))))
  ;; Scalar vector helpers, FNV64 combinators, strings
  (assert-eq! 'u32v-le (u8-ref-u32-le (u32->u8v-le 12345) 0) 12345)
  (assert-eq! 'u64v-le (u8-ref-u64-le (u64->u8v-le 987654321) 0) 987654321)
  (assert-eq! 'f32v-le (u8-ref-f32-le (f32->u8v-le 2.5) 0) 2.5)
  (assert-eq! 'u32s-le (u8vector-length (u32s->u8v-le (list 1 2 3))) 12)
  (assert-true! 'fnv-u16 (> (fnv64-mix-u16-le 14695981039346656037 42) 0))
  (assert-true! 'fnv-cstr (> (fnv64-mix-cstr-bounded 14695981039346656037 "abc" 8) 0))
  (assert-true! 'fnv-f32 (> (fnv64-f32vector (f32vector 1.0 2.0)) 0))
  (assert-eq! 'f32-bits (f32->u32-bits 1.0) #x3F800000)
  (assert-eq! 'trim-ok (str-trim "  hi \t\n") "hi")
  (assert-eq! 'strip-cr (str-strip-cr "abc\r") "abc")
  (assert-eq! 'find-sub (str-find-sub "abcdef" "cd" 0) 2)
  (assert-eq! 'pfx-ok (str-prefix? "ab" "abcd") #t)
  (assert-eq! 'sfx-ok (str-suffix? "cd" "abcd") #t)
  (assert-eq! 'f32-copy (f32vector-length (f32vector-copy (f32vector 1.0 2.0))) 2)
  (assert-eq! 'u8-copy (u8vector-length (u8vector-copy (make-u8vector 5 7))) 5)

  ;; 2. GGUF header, scanner, hardened bounds & invalid array element type
  (let-values (((gbuf gend) (make-sample-gguf-v3)))
    (assert-eq! 'gguf-hdr-valid (gguf-header-valid? gbuf) #t)
    (assert-eq! 'gguf-short-invalid (gguf-header-valid? (make-u8vector 12 0)) #f)
    (let-values (((ver tc kc) (gguf-read-header gbuf)))
      (assert-eq! 'gguf-ver ver 3)
      (assert-eq! 'gguf-tc tc 1)
      (assert-eq! 'gguf-kc kc 3))
    (let ((seen '()))
      (let-values (((ok? pos) (gguf-scan-kv! gbuf gend 3
                                (lambda (k vt _vp _end)
                                  (set! seen (cons (cons k vt) seen))
                                  #t))))
        (assert-eq! 'gguf-scan-ok ok? #t)
        (assert-eq! 'gguf-scan-end pos gend)
        (assert-eq! 'gguf-scan-cnt (length seen) 3)))
    ;; Hardened GGUF OOB / negative / invalid element type rejections
    (assert-eq! 'gguf-skip-neg-pos (gguf-skip-value gbuf gend -1 4 0) #f)
    (assert-eq! 'gguf-skip-oob-end (gguf-skip-value gbuf 999 24 4 0) #f)
    (assert-eq! 'gguf-skip-deep    (gguf-skip-value gbuf gend 24 4 9) #f)
    ;; Zero-length array with invalid element type 99 MUST fail closed (#f)!
    (let ((bad-arr (make-u8vector 16 0)))
      (u8-put-u32-le! bad-arr 0 99)
      (u8-put-u64-le! bad-arr 4 0)
      (assert-eq! 'gguf-arr-bad-et-zero-cnt (gguf-skip-value bad-arr 16 0 9 0) #f))
    (let-values (((s p) (gguf-read-string gbuf 999 0)))
      (assert-eq! 'gguf-rstr-oob s #f)
      (assert-eq! 'gguf-rstr-oob-p p #f))
    (let-values (((ok? _) (gguf-scan-kv! gbuf 999 1 (lambda (_k _v _p _e) #t))))
      (assert-eq! 'gguf-scan-oob ok? #f))
    (let-values (((ok? _) (gguf-scan-kv! gbuf gend -1 (lambda (_k _v _p _e) #t))))
      (assert-eq! 'gguf-scan-neg-kv ok? #f)))
  ;; Control token bytes hardened bounds
  (let ((ct (ascii-string->u8 "<|eot|>")))
    (assert-eq! 'ct-valid (gguf-control-token-bytes? ct 0 7) #t)
    (assert-eq! 'ct-neg   (gguf-control-token-bytes? ct -1 7) #f)
    (assert-eq! 'ct-oob   (gguf-control-token-bytes? ct 4 7) #f))
  (let ((bos (ascii-string->u8 "<s>")))
    (assert-eq! 'ct-bos (gguf-control-token-bytes? bos 0 3) #t))

  ;; 3. IEEE-754 parity hardened bounds & tolerance
  (let ((fa (f32vector 1.0 2.0 3.0))
        (fb (f32vector 1.0 2.0 3.0)))
    (assert-eq! 'parity-eq (parity-equal? FloatParityOps. fa fb 3) #t)
    (assert-eq! 'parity-oob-n (f32-bit-equal? fa fb 9) #f)
    (assert-eq! 'parity-neg-n (f32-bit-equal? fa fb -1) #f)
    (assert-eq! 'tol-ok (f32-within-tol? fa fb 0.01 3) #t)
    (assert-eq! 'tol-neg-fail (f32-within-tol? fa fb -0.1 3) #f)
    (assert-eq! 'tol-nan-fail (f32-within-tol? fa fb +nan.0 3) #f)
    (assert-eq! 'tol-oob-n    (f32-within-tol? fa fb 0.01 9) #f))

  ;; 4. 256B GPU dispatch/blit tape packing & hardened fail-closed bounds
  (let ((tape (make-u8vector 512 0)))
    (tape-pack-dispatch! GpuTapeOps. tape 0 1 7 4 1 1 64 1 1
                         (list (list 0 10 0)) (list (list 0 55)))
    (pack-gpu-blit-copy-256b! tape 1 11 22 1024 0 64)
    (assert-eq! 'blit-copy-kind (u8-ref-u32-le tape 256) 3)
    (assert-eq! 'blit-copy-sz   (u8-ref-u32-le tape 264) 1024)
    (pack-gpu-blit-zero-256b! tape 1 22 512 128)
    (assert-eq! 'blit-zero-kind (u8-ref-u32-le tape 256) 4)
    (assert-eq! 'blit-zero-sz   (u8-ref-u32-le tape 264) 512)
    ;; Out-of-bounds rec-idx rejected
    (assert-true! 'pack-neg-rec-rejects
                  (raises? (lambda () (pack-gpu-dispatch-256b! tape -1 1 1 1 1 1 1 1 1 '() '()))))
    (assert-true! 'pack-oob-rec-rejects
                  (raises? (lambda () (pack-gpu-dispatch-256b! tape 2 1 1 1 1 1 1 1 1 '() '()))))
    (assert-true! 'blit-copy-oob-rejects
                  (raises? (lambda () (pack-gpu-blit-copy-256b! tape 2 1 2 64))))
    (assert-true! 'blit-zero-neg-sz-rejects
                  (raises? (lambda () (pack-gpu-blit-zero-256b! tape 0 1 -4))))
    ;; >12 buffers rejected fail-closed (no silent truncation!)
    (let ((bufs13 (let lp ((i 0) (acc '())) (if (fx>= i 13) acc (lp (fx+ i 1) (cons (list i i 0) acc))))))
      (assert-true! 'pack-13-bufs-rejects
                    (raises? (lambda () (pack-gpu-dispatch-256b! tape 0 1 1 1 1 1 1 1 1 bufs13 '())))))
    ;; >8 immediates rejected fail-closed
    (let ((imms9 (let lp ((i 0) (acc '())) (if (fx>= i 9) acc (lp (fx+ i 1) (cons (list i i) acc))))))
      (assert-true! 'pack-9-imms-rejects
                    (raises? (lambda () (pack-gpu-dispatch-256b! tape 0 1 1 1 1 1 1 1 1 '() imms9)))))
    ;; >64B immediate payload rejected fail-closed
    (assert-true! 'pack-68b-imm-rejects
                  (raises? (lambda () (pack-gpu-dispatch-256b! tape 0 1 1 1 1 1 1 1 1 '()
                                                               (list (list 0 (make-u8vector 65 1)))))))
    ;; Negative grid dim rejected
    (assert-true! 'pack-neg-gx-rejects
                  (raises? (lambda () (pack-gpu-dispatch-256b! tape 0 1 1 -1 1 1 1 1 1 '() '())))))
  (emit-refute-probe! "boundary" "binary-cursor-gguf-and-tape-safety:bounded-256b-tape-gguf-cursor-and-parity"))

(def (run-concurrency-probes!)
  (let-values (((gbuf gend) (make-sample-gguf-v3)))
    (let ((threads
           (let lp ((i 0) (acc '()))
             (if (fx>= i 8)
               acc
               (lp (fx+ i 1)
                   (cons
                     (spawn
                       (lambda ()
                         (let ((tape (make-u8vector 512 0)))
                           (let jlp ((j 0))
                             (when (fx< j 40)
                               (pack-gpu-dispatch-256b! tape (fxand j 1) 1 (fx+ j 10) 4 1 1 64 1 1
                                                        (list (list 0 1 0)) (list (list 0 j)))
                               (assert-eq! 'conc-pso (u8-ref-u32-le tape (fx+ (fx* (fxand j 1) 256) 4)) (fx+ j 10))
                               (let-values (((ok? pos) (gguf-scan-kv! gbuf gend 3 (lambda (_k _v _p _e) #t))))
                                 (assert-eq! 'conc-gguf-ok ok? #t)
                                 (assert-eq! 'conc-gguf-pos pos gend))
                               (jlp (fx+ j 1)))))))
                     acc))))))
      (for-each thread-join! threads)))
  (emit-refute-probe! "concurrency" "binary-cursor-gguf-and-tape-safety:concurrent-8thread-tape-pack-and-gguf-scan-storm"))

(def (run-attack-doc! doc)
  (let ((steps (jlist (jref doc "steps")))
        (tape (make-u8vector 512 0))
        (bufs13 (let lp ((i 0) (acc '())) (if (fx>= i 13) acc (lp (fx+ i 1) (cons (list i i 0) acc))))))
    (for-each
      (lambda (step)
        (let* ((st (jref step "state"))
               (unsafe? (eq? (jref st "unsafeWrite") #t)))
          (when unsafe?
            (let ((oob-rej? (raises? (lambda () (pack-gpu-dispatch-256b! tape 2 1 1 1 1 1 1 1 1 '() '()))))
                  (b13-rej? (raises? (lambda () (pack-gpu-dispatch-256b! tape 0 1 1 1 1 1 1 1 1 bufs13 '())))))
              (when (and oob-rej? b13-rej?)
                (emit-refute-probe! "backward-refute" "binary-cursor-gguf-and-tape-safety:attack:oob-gpu-tape-or-silent-arg-truncation-bypass")
                (displayln "CONFORMANCE-ATTACK-REJECTED oob=true bufs=13")
                (exit 1))))))
      steps)
    (displayln "CONFORMANCE-ATTACK-UNEXPECTED-ACCEPT")
    (exit 0)))

(def (run-attack-trace! path)
  (run-attack-doc! (call-with-input-string (read-file-string path) read-json)))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
    (run-attack-trace! (cadr args)))
   ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
    (for-each replay-one-itf-trace! (cdr args))
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   ((pair? args)
    (for-each replay-one-itf-trace! args)
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   (else
    (displayln "Usage: gxi binary-cursor-gguf-and-tape-safety-itf-conformance.ss <trace.itf.json>")
    (exit 2))))
