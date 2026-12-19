;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF conformance, attack-replay, boundary, and 8-thread SMP
;;; concurrency oracle for `models/oracles/spec-batch-oracles.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        :tao3k/kontinuum/models/oracles/spec-batch-oracles)

(include "itf-harness.ss")

(def (itf-not-unsafe st)
  (let ((u (jref st "unsafeObserved")))
    (when (eq? u #t)
      (error "ITF unsafeObserved=true"))))

(def (itf-assert-true label v)
  (unless v (error (string-append "assertion failed: " label))))

(def (itf-assert-false label v)
  (when v (error (string-append "assertion failed (expected #f): " label))))

(def (itf-assert-eq label a b)
  (unless (equal? a b)
    (error (string-append "assertion failed: " label) a b)))

(def (itf-rejects-error? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (check-boundary-guards!)
  ;; 1. Scope salt & prefix block LCP
  (let ((s1 (oracle-prefix-scope-salt-u64 "tenant-a"))
        (s2 (oracle-prefix-scope-salt-u64 "tenant-b")))
    (itf-assert-true "salt-nonzero" (> s1 0))
    (itf-assert-true "salt-distinct" (not (= s1 s2))))
  (itf-assert-eq "lcp-2" (oracle-prefix-block-lcp-blocks (vector 11 22 33) (vector 11 22 99)) 2)
  (itf-assert-eq "lcp-0" (oracle-prefix-block-lcp-blocks (vector 11) (vector 22)) 0)
  (itf-assert-eq "lcp-short" (oracle-prefix-block-lcp-blocks (vector 11 22) (vector 11 22 33)) 2)

  ;; 2. Spec batch pack wave & keep-blks
  (let* ((reqs (vector (vector 0 4 #f #f)
                       (vector 3 6 #f #t)
                       (vector 5 2 #t #f)))
         (res (oracle-spec-batch-pack-wave reqs 16 128 8)))
    (itf-assert-true "pack-ok" (vector? res))
    (itf-assert-eq "pack-ew" (vector-ref res 0) (vector 4 0 0))
    (itf-assert-eq "pack-ro" (vector-ref res 1) (vector 0 5 0))
    (itf-assert-eq "pack-tot" (vector-ref res 2) 6))
  ;; Cap by row-cap=15, max-seq-w, and avail-w
  (let ((res2 (oracle-spec-batch-pack-wave (vector (vector 120 20 #f #f) (vector 0 20 #f #f)) 10 128 20)))
    (itf-assert-true "pack2-ok" (vector? res2))
    (itf-assert-eq "pack2-tot" (vector-ref res2 2) 10))
  ;; Fail-closed rejections: empty, >64, max-batch<=0, max-seq<=0, neg stride, bad req, neg req-w, oob cur-pos, overflow min-needed
  (itf-assert-false "pack-empty" (oracle-spec-batch-pack-wave (vector) 8 64 4))
  (itf-assert-false "pack-65" (oracle-spec-batch-pack-wave (make-vector 65 (vector 0 0 #f #f)) 128 64 4))
  (itf-assert-false "pack-mb0" (oracle-spec-batch-pack-wave (vector (vector 0 1 #f #f)) 0 64 4))
  (itf-assert-false "pack-ms0" (oracle-spec-batch-pack-wave (vector (vector 0 1 #f #f)) 8 0 4))
  (itf-assert-false "pack-neg-stride" (oracle-spec-batch-pack-wave (vector (vector 0 1 #f #f)) 8 64 -1))
  (itf-assert-false "pack-bad-entry" (oracle-spec-batch-pack-wave (vector 'bad) 8 64 4))
  (itf-assert-false "pack-neg-pos" (oracle-spec-batch-pack-wave (vector (vector -1 1 #f #f)) 8 64 4))
  (itf-assert-false "pack-oob-pos" (oracle-spec-batch-pack-wave (vector (vector 64 1 #f #f)) 8 64 4))
  (itf-assert-false "pack-neg-rw" (oracle-spec-batch-pack-wave (vector (vector 0 -2 #f #f)) 8 64 4))
  (itf-assert-false "pack-min-exceed" (oracle-spec-batch-pack-wave (vector (vector 0 0 #f #f) (vector 0 0 #f #f)) 1 64 4))
  (itf-assert-eq "keep-blks-ok" (oracle-spec-batch-keep-blks 16 1 16) 2)
  (itf-assert-eq "keep-blks-bad" (oracle-spec-batch-keep-blks -1 1 16) 0)
  (itf-assert-eq "keep-blks-0acc" (oracle-spec-batch-keep-blks 0 0 16) 0)
  (itf-assert-eq "keep-blks-0tpb" (oracle-spec-batch-keep-blks 0 1 0) 0)

  ;; 3. UTF-8 decode & BPE greedy merge
  (let-values (((cp used) (oracle-utf8-decode-cp (u8vector 65) 1)))
    (itf-assert-eq "utf8-A" cp 65)
    (itf-assert-eq "utf8-A-used" used 1))
  (itf-assert-eq "bpe-merge-ok"
    (oracle-bpe-greedy-merge '(1 2 3 2 3) '((2 3 0 23) (1 23 1 123)))
    '(123 23))
  (itf-assert-eq "bpe-merge-single" (oracle-bpe-greedy-merge '(7) '()) '(7))
  (itf-assert-true "bpe-bad-id-reject"
    (itf-rejects-error? (lambda () (oracle-bpe-greedy-merge '(1 "bad") '()))))
  (itf-assert-true "bpe-neg-rank-reject"
    (itf-rejects-error? (lambda () (oracle-bpe-greedy-merge '(1 2) '((1 2 -1 9))))))

  ;; 4. Safetensors header bounds, shard filename safety (including NUL/ctrl/colon), GGUF align-up, FNV span
  (itf-assert-true "st-hdr-ok" (oracle-st-hdr-bounds-valid? 1024 64 4096))
  (itf-assert-false "st-hdr-small-file" (oracle-st-hdr-bounds-valid? 15 4 4096))
  (itf-assert-false "st-hdr-zero" (oracle-st-hdr-bounds-valid? 1024 0 4096))
  (itf-assert-false "st-hdr-over-max" (oracle-st-hdr-bounds-valid? 1024 500 256))
  (itf-assert-false "st-hdr-over-file" (oracle-st-hdr-bounds-valid? 64 60 4096))
  (itf-assert-true "shard-ok" (oracle-st-shard-filename-safe? "model-00001-of-00002.safetensors"))
  (itf-assert-false "shard-empty" (oracle-st-shard-filename-safe? ""))
  (itf-assert-false "shard-dot" (oracle-st-shard-filename-safe? ".hidden"))
  (itf-assert-false "shard-slash" (oracle-st-shard-filename-safe? "a/b.st"))
  (itf-assert-false "shard-bslash" (oracle-st-shard-filename-safe? "a\\b.st"))
  (itf-assert-false "shard-dotdot" (oracle-st-shard-filename-safe? "a..b.st"))
  (itf-assert-false "shard-nul" (oracle-st-shard-filename-safe? (string-append "a" (string #\nul) "b.st")))
  (itf-assert-false "shard-ctrl" (oracle-st-shard-filename-safe? (string-append "a" (string #\newline) "b.st")))
  (itf-assert-false "shard-del" (oracle-st-shard-filename-safe? (string-append "a" (string (integer->char 127)) "b.st")))
  (itf-assert-false "shard-colon" (oracle-st-shard-filename-safe? "C:evil.st"))
  (itf-assert-false "shard-long" (oracle-st-shard-filename-safe? (make-string 250 #\a)))
  (itf-assert-eq "gguf-align-ok" (oracle-gguf-align-up 33 32 1024) 64)
  (itf-assert-eq "gguf-align-bad-pow2" (oracle-gguf-align-up 33 30 1024) -1)
  (itf-assert-eq "gguf-align-bad-0" (oracle-gguf-align-up 33 0 1024) -1)
  (itf-assert-eq "gguf-align-bad-big" (oracle-gguf-align-up 33 8192 100000) -1)
  (itf-assert-eq "gguf-align-neg-pos" (oracle-gguf-align-up -1 32 1024) -1)
  (itf-assert-eq "gguf-align-neg-fs" (oracle-gguf-align-up 0 32 -1) -1)
  (itf-assert-eq "gguf-align-oob" (oracle-gguf-align-up 1025 32 1024) -1)
  (let ((buf (u8vector 1 2 3 4)))
    (itf-assert-true "fnv-span-ok" (> (oracle-format-fnv64-span-u8 buf 1 2) 0))
    (itf-assert-eq "fnv-span-oob" (oracle-format-fnv64-span-u8 buf 2 5) 0)
    (itf-assert-eq "fnv-span-neg" (oracle-format-fnv64-span-u8 buf -1 2) 0))

  ;; 5. PLAS / FIFO step oracle
  (let ((progs (vector (vector #t 10 5 2 1)
                       (vector #t 20 1 1 2)
                       (vector #t 30 1 3 0)
                       (vector #f 40 0 1 0))))
    (let-values (((picked next) (oracle-plas-step progs 2 #t)))
      (itf-assert-eq "plas-picked" picked '(30 20))
      (itf-assert-false "plas-finished-20" (vector-ref (vector-ref next 1) 0)))
    (let-values (((picked-fifo _n2) (oracle-plas-step progs 2 #f)))
      (itf-assert-eq "fifo-picked" picked-fifo '(30 10))))
  (itf-assert-true "plas-neg-budget-reject"
    (itf-rejects-error? (lambda () (oracle-plas-step (vector (vector #t 1 0 1 0)) -1 #t))))
  (itf-assert-true "plas-bad-entry-reject"
    (itf-rejects-error? (lambda () (oracle-plas-step (vector (vector #t 1 -1 1 0)) 1 #t))))

  ;; 6. 12-dtype matrix bytes, MXFP4 shared exp, FWHT block valid, spec mask resolve
  (for-each
    (lambda (dt)
      (itf-assert-true "dtype-pos" (> (oracle-dtype-matrix-bytes dt 4 256) 0)))
    '(0 1 2 3 4 5 6 7 8 9 10 11))
  (itf-assert-eq "dtype-bad-dt" (oracle-dtype-matrix-bytes 12 4 256) 0)
  (itf-assert-eq "dtype-neg-dt" (oracle-dtype-matrix-bytes -1 4 256) 0)
  (itf-assert-eq "dtype-q4-misalign" (oracle-dtype-matrix-bytes 2 4 30) 0)
  (itf-assert-eq "dtype-q8-misalign" (oracle-dtype-matrix-bytes 6 4 30) 0)
  (itf-assert-eq "dtype-0rows" (oracle-dtype-matrix-bytes 0 0 256) 0)
  (itf-assert-eq "mxfp4-zero" (oracle-mxfp4-shared-exp-safe 0.0) 127)
  (itf-assert-eq "mxfp4-nan" (oracle-mxfp4-shared-exp-safe +nan.0) 127)
  (itf-assert-eq "mxfp4-huge" (oracle-mxfp4-shared-exp-safe 1.0e100) 252)
  (itf-assert-eq "mxfp4-sub" (oracle-mxfp4-shared-exp-safe 1.0e-320) 0)
  (let ((e6 (oracle-mxfp4-shared-exp-safe 6.0)))
    (itf-assert-eq "mxfp4-6" e6 127))
  (itf-assert-true "fwht-ok" (oracle-fwht-block-valid? 256 64))
  (itf-assert-false "fwht-nonpow2" (oracle-fwht-block-valid? 256 48))
  (itf-assert-false "fwht-nondiv" (oracle-fwht-block-valid? 100 64))
  (itf-assert-false "fwht-0" (oracle-fwht-block-valid? 0 64))
  (itf-assert-eq "mask-fail-dfa" (oracle-spec-mask-resolve #t #f #f #t 10) 'mask-failed)
  (itf-assert-eq "mask-fail-inter" (oracle-spec-mask-resolve #t #t #t #f 10) 'mask-failed)
  (itf-assert-eq "mask-uncon" (oracle-spec-mask-resolve #f #t #f #t 0) 'unconstrained)
  (itf-assert-eq "mask-unsat" (oracle-spec-mask-resolve #t #t #f #t 0) 'unsat)
  (itf-assert-eq "mask-ready" (oracle-spec-mask-resolve #t #t #t #t 5) 'ready)

  (emit-refute-probe! "boundary"
    "spec-batch-pack-shard-and-plas-oracle-safety:pack-lcp-bpe-shard-gguf-plas-dtype-and-mask-bounds"))

(def (check-concurrency-storm!)
  (let ((threads
         (let lp ((tid 0) (acc '()))
           (if (fx>= tid 8)
             acc
             (let ((t (spawn
                        (lambda ()
                          (let iter ((k 0))
                            (when (fx< k 15)
                              (let* ((reqs (vector (vector k 4 #f #f) (vector (fx+ k 1) 3 #f #f)))
                                     (res (oracle-spec-batch-pack-wave reqs 16 128 8))
                                     (progs (vector (vector #t 1 k 2 0) (vector #t 2 0 2 1))))
                                (unless (and (vector? res)
                                             (<= (vector-ref res 2) 16)
                                             (oracle-st-shard-filename-safe? "shard-01.safetensors")
                                             (not (oracle-st-shard-filename-safe? (string-append "bad" (string #\nul) "x"))))
                                  (error "concurrent spec-batch oracle mismatch" tid k))
                                (let-values (((picked _next) (oracle-plas-step progs 1 #t)))
                                  (unless (fx= (length picked) 1)
                                    (error "concurrent plas mismatch" tid k))))
                              (iter (fx+ k 1))))))))
               (lp (fx+ tid 1) (cons t acc)))))))
    (for-each thread-join! threads))
  (emit-refute-probe! "concurrency"
    "spec-batch-pack-shard-and-plas-oracle-safety:concurrent-8thread-spec-batch-and-plas-oracle-storm"))

(def (replay-trace! path)
  (let ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jref doc "schema") "leanpoo.attack-trace.v1")
      (verify-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (itf-assert-true "trace-nonempty" (pair? states))
        (for-each
          (lambda (st)
            (itf-not-unsafe st)
            (let* ((mb (jint (jref st "maxBatch")))
                   (ms (jint (jref st "maxSeqLen")))
                   (stride (jint (jref st "draftStride")))
                   (budget (jint (jref st "plasBudget")))
                   (mstate (jint (jref st "maskState")))
                   (res (oracle-spec-batch-pack-wave (vector (vector 0 2 #f #f)) mb ms stride)))
              (itf-assert-true "trace-pack-ok" (vector? res))
              (let-values (((_p _n) (oracle-plas-step (vector (vector #t 1 0 2 0)) budget #t)))
                (itf-assert-true "trace-mask-range" (and (fx>= mstate 0) (fx<= mstate 3))))))
          states)))))

(def (verify-attack-doc! doc)
  (let* ((steps (jlist (jref doc "steps")))
         (final-st (jref (car (reverse steps)) "state")))
    (itf-assert-true "attack-final-unsafe" (eq? (jref final-st "unsafeObserved") #t))
    (itf-assert-false "attack-neg-stride-blocked"
      (oracle-spec-batch-pack-wave (vector (vector 0 2 #f #f)) 16 128 -3))
    (itf-assert-false "attack-nul-shard-blocked"
      (oracle-st-shard-filename-safe? (string-append "bad" (string #\nul) ".st")))
    (itf-assert-true "attack-neg-budget-blocked"
      (itf-rejects-error? (lambda () (oracle-plas-step (vector (vector #t 1 0 2 0)) -1 #t))))
    (emit-refute-probe! "backward-refute"
      "spec-batch-pack-shard-and-plas-oracle-safety:attack:negative-stride-nul-shard-or-negative-plas-budget-bypass")
    (displayln "[ATTACK-REJECTED] spec-batch-pack-shard-and-plas-oracle-safety")
    (exit 1)))

(def (main . args)
  (cond
    ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
     (verify-attack-doc! (call-with-input-string (read-file-string (cadr args)) read-json)))
    ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
     (for-each replay-trace! (cdr args))
     (check-boundary-guards!)
     (check-concurrency-storm!)
     (displayln "CONFORMANCE-OK spec-batch-pack-shard-and-plas-oracle-safety"))
    ((pair? args)
     (replay-trace! (car args))
     (check-boundary-guards!)
     (check-concurrency-storm!)
     (displayln "CONFORMANCE-OK spec-batch-pack-shard-and-plas-oracle-safety"))
    (else
     (check-boundary-guards!)
     (check-concurrency-storm!)
     (displayln "CONFORMANCE-OK spec-batch-pack-shard-and-plas-oracle-safety"))))
