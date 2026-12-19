;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `models/oracles/tokenizer-and-ternary-oracles.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/models/oracles/tokenizer-and-ternary-oracles)

(include "conformance-funflow-runner.ss")

(def (make-sample-ptq1-block)
  (let ((bp (make-u8vector 28 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i 26))
      (u8vector-set! bp i (fxmodulo (fx* (fx+ i 1) 37) 243)))
    (u8vector-set! bp 26 #x00)
    (u8vector-set! bp 27 #x3C)
    bp))

(.def (TokenizerTernaryConformanceSpec. @ ConformanceFunflowSpec.)
  target-name:          "tokenizer-and-ternary-oracle-boundary-safety"
  source-path:          "models/oracles/tokenizer-and-ternary-oracles.ss"
  boundary-probe-id:    "tokenizer-and-ternary-oracle-boundary-safety:bpe-utf8-specials-q2t-ptq1-ssm-and-cuda-bounds"
  concurrency-probe-id: "tokenizer-and-ternary-oracle-boundary-safety:concurrent-8thread-bpe-q2t-and-ssm-oracle-storm"
  attack-probe-id:      "tokenizer-and-ternary-oracle-boundary-safety:attack:oob-ptq1-trit-negative-ssm-or-negative-cuda-flags-bypass"
  worker-threads:       8
  worker-iters:         12

  replay-state!:
  (lambda (st)
    (let ((b (cf-jint (cf-jref st "bpeByte")))
          (idx (cf-jint (cf-jref st "tritIdx")))
          (flags (cf-jint (cf-jref st "cudaFlags")))
          (allow? (cf-jbool (cf-jref st "q2tAllowed")))
          (bp (make-sample-ptq1-block)))
      (cf-assert-eq! "trace-bpe-inv" (oracle-bpe-cp-to-byte (oracle-bpe-byte-to-cp b)) b)
      (let ((q (oracle-ptq1-trit-q-at bp idx)))
        (cf-assert-true! "trace-trit-range" (and (fx>= q 0) (fx<= q 2))))
      (when allow?
        (cf-assert-true! "trace-cuda-ok" (oracle-cuda-ptq1-q2t-allowed? flags 11 256)))))

  boundary-check!:
  (lambda ()
    ;; 1. Exact 256-byte BPE bijection & invalid cp bounds
    (do ((b 0 (fx+ b 1))) ((fx>= b 256))
      (cf-assert-eq! "bpe-bij" (oracle-bpe-cp-to-byte (oracle-bpe-byte-to-cp b)) b))
    (cf-assert-eq! "bpe-cp-neg" (oracle-bpe-cp-to-byte -1) -1)
    (cf-assert-eq! "bpe-cp-324" (oracle-bpe-cp-to-byte 324) -1)
    ;; 2. Strict RFC 3629 UTF-8 step decoder
    (cf-assert-eq! "utf8-oob" (oracle-utf8-decode-step (u8vector 65) -1) '(0 . 0))
    (cf-assert-eq! "utf8-ascii" (oracle-utf8-decode-step (u8vector 65) 0) '(65 . 1))
    (cf-assert-eq! "utf8-2b" (oracle-utf8-decode-step (u8vector #xC3 #xA9) 0) '(#xE9 . 2))
    (cf-assert-eq! "utf8-3b" (oracle-utf8-decode-step (u8vector #xE2 #x82 #xAC) 0) '(#x20AC . 3))
    (cf-assert-eq! "utf8-4b" (oracle-utf8-decode-step (u8vector #xF0 #x9F #x98 #x80) 0) '(#x1F600 . 4))
    (cf-assert-eq! "utf8-overlong" (oracle-utf8-decode-step (u8vector #xC0 #x80) 0) '(#xC0 . 1))
    (cf-assert-eq! "utf8-surrogate" (oracle-utf8-decode-step (u8vector #xED #xA0 #x80) 0) '(#xED . 1))
    (cf-assert-eq! "utf8-gt-10ffff" (oracle-utf8-decode-step (u8vector #xF4 #x90 #x80 #x80) 0) '(#xF4 . 1))
    ;; 3. Special-token mask & splitter tolerating non-string/empty entries
    (let* ((specials '("[INST]" "[/INST]" "" 42 "<s>"))
           (mask (oracle-special-first-mask-build specials))
           (segs (oracle-bpe-split-specials (string->utf8 "[INST]hi[/INST]") specials)))
      (cf-assert-true! "mask-has" (oracle-special-first-mask-has? mask (char->integer #\[)))
      (cf-assert-false! "mask-bad-len" (oracle-special-first-mask-has? (vector 0 0) 65))
      (cf-assert-eq! "split-3" segs '((special . "[INST]") (bytes . 2) (special . "[/INST]"))))
    ;; 4. f16, Q2T magic, PTQ1 repack & dot + bounds rejections
    (cf-assert-eq! "f16-0" (oracle-f16-bits->f32 0) 0.0)
    (cf-assert-eq! "f16-1" (oracle-f16-bits->f32 #x3C00) 1.0)
    (cf-assert-true! "f16-sub" (> (oracle-f16-bits->f32 1) 0.0))
    (cf-assert-true! "f16-inf" (infinite? (oracle-f16-bits->f32 #x7C00)))
    (cf-assert-true! "f16-nan" (nan? (oracle-f16-bits->f32 #x7E00)))
    (cf-assert-eq! "q2t-0" (oracle-q2t-code-to-f32-magic 0) -1.0)
    (cf-assert-eq! "q2t-1" (oracle-q2t-code-to-f32-magic 1) 0.0)
    (cf-assert-eq! "q2t-2" (oracle-q2t-code-to-f32-magic 2) 1.0)
    (let* ((bp (make-sample-ptq1-block))
           (rep (oracle-ptq1-to-q2t-repack-block bp))
           (x128 (make-vector 128 1.0))
           (dot (oracle-q2t-block-dot-f32 (car rep) (cdr rep) x128)))
      (cf-assert-eq! "scale-1" (cdr rep) #x3C00)
      (cf-assert-true! "dot-fin" (finite? dot))
      (cf-assert-true! "trit-neg" (cf-rejects-error? (lambda () (oracle-ptq1-trit-q-at bp -1))))
      (cf-assert-true! "trit-128" (cf-rejects-error? (lambda () (oracle-ptq1-trit-q-at bp 128))))
      (cf-assert-true! "trit-short" (cf-rejects-error? (lambda () (oracle-ptq1-trit-q-at (make-u8vector 10 0) 0))))
      (cf-assert-true! "repack-short" (cf-rejects-error? (lambda () (oracle-ptq1-to-q2t-repack-block (make-u8vector 27 0)))))
      ;; Buffers strictly > 28 bytes (padded slice) MUST be accepted (kills fx< -> fx> on L253)
      (let ((bp32 (make-u8vector 32 0)))
        (subu8vector-move! bp 0 28 bp32 0)
        (cf-assert-eq! "repack-padded-32" (cdr (oracle-ptq1-to-q2t-repack-block bp32)) #x3C00))
      (cf-assert-true! "dot-bad-w" (cf-rejects-error? (lambda () (oracle-q2t-block-dot-f32 (vector 0) #x3C00 x128))))
      (cf-assert-true! "dot-short-x" (cf-rejects-error? (lambda () (oracle-q2t-block-dot-f32 (car rep) #x3C00 (make-vector 64 1.0))))))
    ;; 5. Q2T bytes, align64, Hybrid SSM / GDN sizes & CUDA DAG custody gates
    (cf-assert-eq! "q2t-b0" (oracle-q2t-total-bytes 0) 0)
    (cf-assert-eq! "q2t-bneg" (oracle-q2t-total-bytes -3) 0)
    (cf-assert-eq! "q2t-b4" (oracle-q2t-total-bytes 4) 136)
    (cf-assert-eq! "al64-0" (oracle-align64 0) 0)
    (cf-assert-eq! "al64-65" (oracle-align64 65) 128)
    (let* ((snap (oracle-hybrid-ssm-snapshot-bytes 8 4 64 64 4))
           (slab (oracle-hybrid-ssm-slab-bytes 4 snap 2 16 128)))
      (cf-assert-true! "snap-al" (and (fx> snap 0) (fx= (fxand snap 63) 0)))
      (cf-assert-true! "slab-al" (and (fx> slab 0) (fx= (fxand slab 63) 0))))
    (cf-assert-eq! "gdn-f16" (oracle-gdn-state-f16-bytes 8 64 64) 65536)
    (cf-assert-eq! "snap-neg" (oracle-hybrid-ssm-snapshot-bytes -8 -4 64 64 4) 0)
    (cf-assert-eq! "slab-neg" (oracle-hybrid-ssm-slab-bytes -2 64 2 16 128) 0)
    (cf-assert-eq! "gdn-neg" (oracle-gdn-state-f16-bytes -8 -64 64) 0)
    (cf-assert-true! "cuda-q2t-ok" (oracle-cuda-ptq1-q2t-allowed? 1048576 11 256))
    (cf-assert-false! "cuda-q2t-neg" (oracle-cuda-ptq1-q2t-allowed? -1 11 256))
    (cf-assert-true! "cuda-gdn-ok" (oracle-cuda-gdn-state-f16-allowed? 2097152 #f))
    (cf-assert-false! "cuda-gdn-det" (oracle-cuda-gdn-state-f16-allowed? 2097152 #t))
    (cf-assert-false! "cuda-gdn-neg" (oracle-cuda-gdn-state-f16-allowed? -1025 #f)))

  properties:
  (list
    (cf-property 'ptq1-pbt-all-trits-in-0-1-2
      (gen-fixnum-range 0 127)
      (lambda (_spec idx)
        (let ((q (oracle-ptq1-trit-q-at (make-sample-ptq1-block) idx)))
          (and (fx>= q 0) (fx<= q 2))))
      trials: 50 seed: 29011)
    (cf-property 'cuda-pbt-negative-flags-never-admitted
      (gen-fixnum-range -100000 -1)
      (lambda (_spec neg-flags)
        (and (not (oracle-cuda-ptq1-q2t-allowed? neg-flags 11 256))
             (not (oracle-cuda-gdn-state-f16-allowed? neg-flags #f))))
      trials: 30 seed: 29012))

  worker-setup: (lambda () (list (make-sample-ptq1-block) (make-vector 128 0.5) (string->utf8 "[INST]storm[/INST]")))
  worker-step!:
  (lambda (ctx tid k)
    (let* ((bp (car ctx)) (x128 (cadr ctx)) (txt (caddr ctx))
           (b (fxmodulo (fx+ (fx* tid 17) k) 256))
           (rep (oracle-ptq1-to-q2t-repack-block bp))
           (dot (oracle-q2t-block-dot-f32 (car rep) (cdr rep) x128))
           (segs (oracle-bpe-split-specials txt '("[INST]" "[/INST]" "" 99 "<s>")))
           (slab (oracle-hybrid-ssm-slab-bytes 2 1024 2 16 128)))
      (unless (and (fx= (oracle-bpe-cp-to-byte (oracle-bpe-byte-to-cp b)) b)
                   (finite? dot) (fx= (length segs) 3) (fx> slab 0)
                   (oracle-cuda-ptq1-q2t-allowed? 1048576 11 128)
                   (not (oracle-cuda-ptq1-q2t-allowed? -1 11 128)))
        (error "concurrent tokenizer/ternary oracle invariant failed" tid k))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((bp (make-sample-ptq1-block)))
      (cf-assert-true! "attack-oob-trit"
        (cf-rejects-error? (lambda () (oracle-ptq1-trit-q-at bp (cf-jint (cf-jref final-st "tritIdx"))))))
      (cf-assert-eq! "attack-neg-ssm"
        (oracle-hybrid-ssm-slab-bytes -1 (cf-jint (cf-jref final-st "ssmSlabBytes")) 1 16 64) 0)
      (cf-assert-false! "attack-neg-cuda"
        (oracle-cuda-ptq1-q2t-allowed? (cf-jint (cf-jref final-st "cudaFlags")) 11 256)))))

(def (main . args)
  (conformance-funflow-main! TokenizerTernaryConformanceSpec. args))
