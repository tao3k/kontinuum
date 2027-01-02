;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `models/oracles/core-spec-sampler-oracles.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/models/oracles/core-spec-sampler-oracles)

(include "conformance-funflow-runner.ss")

(.def (CoreSpecSamplerOraclesSpec. @ ConformanceFunflowSpec.)
  target-name:          "core-spec-sampler-oracle-contract-safety"
  source-path:          "models/oracles/core-spec-sampler-oracles.ss"
  boundary-probe-id:    "core-spec-sampler-oracle-contract-safety:merkle-ngram-tree-splitk-bitset-and-sampler-bounds"
  concurrency-probe-id: "core-spec-sampler-oracle-contract-safety:concurrent-8thread-spec-splitk-and-sampler-storm"
  attack-probe-id:      "core-spec-sampler-oracle-contract-safety:attack:short-mask-jagged-splitk-or-nan-temperature-bypass"
  worker-threads:       8
  worker-iters:         10

  replay-state!:
  (lambda (st)
    (let* ((vs (cf-jint (cf-jref st "vocabSize")))
           (pop (cf-jint (cf-jref st "allowedPopcount")))
           (dl (cf-jint (cf-jref st "draftLen")))
           (al (cf-jint (cf-jref st "acceptedLen")))
           (sp (cf-jint (cf-jref st "splitCount")))
           (ct (cf-jint (cf-jref st "chosenToken"))))
      (cf-assert-true! "trace-vs" (fx>= vs 4))
      (cf-assert-true! "trace-pop" (and (fx>= pop 1) (fx<= pop vs)))
      (cf-assert-true! "trace-acc" (and (fx>= al 1) (fx<= al (fx+ dl 1))))
      (cf-assert-true! "trace-sp" (fx>= sp 1))
      (cf-assert-true! "trace-tok" (and (fx>= ct 0) (fx< ct vs)))
      (let ((allow (let lp ((i 0) (acc '())) (if (fx>= i pop) acc (lp (fx+ i 1) (cons i acc))))))
        (cf-assert-eq! "trace-bitset" (oracle-dfa-bitset-intersect-popcount vs allow '()) pop))
      (let* ((drafts (make-vector dl 7))
             (oracle (let ((v (make-vector (fx+ dl 1) 7)))
                       (when (fx<= al dl) (vector-set! v (fx- al 1) 9))
                       v))
             (acc-vec (oracle-spec-verify-greedy drafts oracle)))
        (cf-assert-eq! "trace-greedy-len" (vector-length acc-vec) al))))

  boundary-check!:
  (lambda ()
    ;; 1. Prefix block Merkle hash
    (let ((h1 (oracle-prefix-block-hashes '#(10 20 30 40 50) 2 123))
          (h2 (oracle-prefix-block-hashes '#(10 20 30 40 50) 2 123))
          (h3 (oracle-prefix-block-hashes '#(10 20 30 40 50) 2 124)))
      (cf-assert-eq! "hash-blks" (vector-length h1) 2)
      (cf-assert-eq! "hash-det" h1 h2)
      (cf-assert-true! "hash-salt-diff" (not (equal? h1 h3))))
    (cf-assert-true! "hash-reject-tpb0"
      (cf-rejects-error? (lambda () (oracle-prefix-block-hashes '#(1 2) 0 0))))
    (cf-assert-true! "hash-reject-nonint"
      (cf-rejects-error? (lambda () (oracle-prefix-block-hashes '#("bad" 2) 2 0))))

    ;; 2. Speculative N-gram, Tree Branches, Greedy Verify & Keep-Blocks
    (let ((hist '#(1 2 3 9 1 2 4 8 1 2 5 7 1 2)))
      (let ((ng (oracle-spec-propose-ngram hist 3 2)))
        (cf-assert-true! "ngram-nonempty" (and (fx>= (vector-length ng) 1) (fx<= (vector-length ng) 3)))
        (cf-assert-eq! "ngram-latest-match" (vector-ref ng 0) 5))
      (cf-assert-eq! "ngram-short-hist" (oracle-spec-propose-ngram '#(1 2 3) 3 2) '#())
      (cf-assert-eq! "ngram-zero-w" (oracle-spec-propose-ngram hist 0 2) '#())
      (let ((brs (oracle-spec-propose-tree-branches hist 3 2 6)))
        (cf-assert-eq! "tree-branches-3" (length brs) 3)
        (let ((leads (map (lambda (b) (vector-ref b 0)) brs)))
          (cf-assert-eq! "tree-leads-distinct" leads '(5 4 3))))
      (cf-assert-eq! "tree-zero-cap" (oracle-spec-propose-tree-branches hist 3 2 0) '()))
    (cf-assert-eq! "verify-all-match"
      (oracle-spec-verify-greedy '#(10 20) '#(10 20 30)) '#(10 20 30))
    (cf-assert-eq! "verify-mismatch"
      (oracle-spec-verify-greedy '#(10 20) '#(10 99 30)) '#(10 99))
    (cf-assert-true! "verify-len-mismatch-err"
      (cf-rejects-error? (lambda () (oracle-spec-verify-greedy '#(10 20) '#(10 20)))))
    (cf-assert-eq! "keep-blks-exact" (oracle-spec-keep-blocks 15 2 16) 2)
    (cf-assert-true! "keep-blks-neg-pos" (cf-rejects-error? (lambda () (oracle-spec-keep-blocks -1 1 16))))
    (cf-assert-true! "keep-blks-zero-acc" (cf-rejects-error? (lambda () (oracle-spec-keep-blocks 0 0 16))))
    (cf-assert-true! "keep-blks-zero-tpb" (cf-rejects-error? (lambda () (oracle-spec-keep-blocks 0 1 0))))

    ;; 3. Split-K Flash-Decoding GQA parity + newly hardened geometry/NaN rejections
    (let* ((scores '#(1.0 2.0 0.5 3.0 1.5))
           (vmat   '#(#(1.0 0.0) #(0.0 2.0) #(3.0 1.0) #(2.0 4.0) #(1.0 1.0)))
           (o1 (oracle-splitk-gqa-combine scores vmat 1))
           (o2 (oracle-splitk-gqa-combine scores vmat 2))
           (o4 (oracle-splitk-gqa-combine scores vmat 4))
           (o7 (oracle-splitk-gqa-combine scores vmat 7)))
      (cf-assert-true! "splitk-1-2-parity"
        (and (< (abs (- (vector-ref o1 0) (vector-ref o2 0))) 1e-12)
             (< (abs (- (vector-ref o1 1) (vector-ref o2 1))) 1e-12)))
      (cf-assert-true! "splitk-1-4-parity"
        (< (abs (- (vector-ref o1 0) (vector-ref o4 0))) 1e-12))
      (cf-assert-true! "splitk-1-7-parity"
        (< (abs (- (vector-ref o1 1) (vector-ref o7 1))) 1e-12))
      (cf-assert-true! "splitk-reject-0splits"
        (cf-rejects-error? (lambda () (oracle-splitk-gqa-combine scores vmat 0))))
      (cf-assert-true! "splitk-reject-jagged"
        (cf-rejects-error? (lambda () (oracle-splitk-gqa-combine '#(1.0 2.0) '#(#(1.0 2.0) #(1.0)) 1))))
      (cf-assert-true! "splitk-reject-empty-row"
        (cf-rejects-error? (lambda () (oracle-splitk-gqa-combine '#(1.0) '#(#()) 1))))
      (cf-assert-true! "splitk-reject-nan-score"
        (cf-rejects-error? (lambda () (oracle-splitk-gqa-combine (vector +nan.0) '#(#(1.0)) 1))))
      (cf-assert-true! "splitk-reject-nan-val"
        (cf-rejects-error? (lambda () (oracle-splitk-gqa-combine '#(1.0) (vector (vector +nan.0)) 1)))))

    ;; 4. DFA Bitset intersection + SplitMix64 uniform & choice-seed
    (cf-assert-eq! "bitset-oob-ignored"
      (oracle-dfa-bitset-intersect-popcount 8 '(-1 0 1 2 8 99) '(1 99)) 2)
    (cf-assert-eq! "bitset-nonpos-vocab"
      (oracle-dfa-bitset-intersect-popcount 0 '(0 1) '()) 0)
    (let ((u (oracle-sampler-uniform 42 7)))
      (cf-assert-true! "uniform-range" (and (>= u 0.0) (< u 1.0))))
    (cf-assert-eq! "choice-seed-0-id" (oracle-sampler-choice-seed 98765 0) 98765)
    (cf-assert-true! "choice-seed-1-diff" (not (= (oracle-sampler-choice-seed 98765 1) 98765)))

    ;; 5. Deterministic multi-mode sampler + hardened mask/hyperparameter rejections
    (let ((logits '#(1.0 3.0 2.0 3.0 -1.0)))
      ;; Tie-break ascending by tok-id -> token 1 wins over token 3; verify exact top-N ids & logprobs
      (let ((g (oracle-sample-logits-ex logits #f '() '() 0.0 1.0 0.0 0 1.0 0.0 0.0 42 0 3 #t)))
        (cf-assert-eq! "greedy-tie-break" (vector-ref g 0) 1)
        (cf-assert-true! "greedy-lp-le0" (<= (vector-ref g 1) 0.0))
        (cf-assert-eq! "greedy-top-n" (vector-length (vector-ref g 2)) 3)
        (cf-assert-eq! "greedy-top-ids" (vector-ref g 2) '#(1 3 2))
        (cf-assert-true! "greedy-top0-lp-neg" (< (vector-ref (vector-ref g 3) 0) 0.0)))
      ;; Stochastic + top-k + top-p + min-p + penalties + clamped bias + NaN bias ignored
      (let ((s1 (oracle-sample-logits-ex logits '#u8(1 1 1 1 0) '(1 1)
                  (list (cons 2 500.0) (cons 0 +nan.0)) 0.8 0.9 0.05 3 1.2 0.2 0.1 77 3 2 #t))
            (s2 (oracle-sample-logits-ex logits '#u8(1 1 1 1 0) '(1 1)
                  (list (cons 2 500.0) (cons 0 +nan.0)) 0.8 0.9 0.05 3 1.2 0.2 0.1 77 3 2 #t)))
        (cf-assert-eq! "stoch-det" s1 s2)
        (cf-assert-true! "stoch-allowed" (fx< (vector-ref s1 0) 4)))
      ;; Stochastic sampling must sample non-greedy tail tokens when top-p=1.0,
      ;; and nucleus top-p=0.5 must strictly prune the tail when p0 > 0.5.
      (let* ((two-logits '#(1.0 0.0))
             (seen-tail-full?
               (let lp ((st 0) (seen? #f))
                 (if (fx>= st 24)
                   seen?
                   (let ((r (oracle-sample-logits-ex two-logits #f '() '() 1.0 1.0 0.0 0 1.0 0.0 0.0 42 st 0 #f)))
                     (lp (fx+ st 1) (or seen? (fx= (vector-ref r 0) 1)))))))
             (seen-tail-nuc?
               (let lp ((st 0) (seen? #f))
                 (if (fx>= st 24)
                   seen?
                   (let ((r (oracle-sample-logits-ex two-logits #f '() '() 1.0 0.5 0.0 0 1.0 0.0 0.0 42 st 0 #f)))
                     (lp (fx+ st 1) (or seen? (fx= (vector-ref r 0) 1))))))))
        (cf-assert-true! "stoch-full-samples-tail" seen-tail-full?)
        (cf-assert-eq! "stoch-top-p-prunes-tail" seen-tail-nuc? #f))
      ;; Unsatisfiable mask -> -1
      (let ((u (oracle-sample-logits-ex logits '#u8(0 0 0 0 0) '() '() 0.0 1.0 0.0 0 1.0 0.0 0.0 1 0 0 #f)))
        (cf-assert-eq! "unsat-mask-neg1" (vector-ref u 0) -1))
      ;; Fail-closed invalid mask length & invalid hyperparameters
      (cf-assert-true! "reject-short-mask"
        (cf-rejects-error?
          (lambda () (oracle-sample-logits-ex logits '#u8(1 1) '() '() 0.0 1.0 0.0 0 1.0 0.0 0.0 1 0 0 #f))))
      (cf-assert-true! "reject-neg-temp"
        (cf-rejects-error?
          (lambda () (oracle-sample-logits-ex logits #f '() '() -0.5 1.0 0.0 0 1.0 0.0 0.0 1 0 0 #f))))
      (cf-assert-true! "reject-nan-temp"
        (cf-rejects-error?
          (lambda () (oracle-sample-logits-ex logits #f '() '() +nan.0 1.0 0.0 0 1.0 0.0 0.0 1 0 0 #f))))
      (cf-assert-true! "reject-nonpos-rep-pen"
        (cf-rejects-error?
          (lambda () (oracle-sample-logits-ex logits #f '() '() 0.7 1.0 0.0 0 0.0 0.0 0.0 1 0 0 #f))))))

  properties:
  (list
    (cf-property 'uniform-always-in-unit-interval
      (gen-fixnum-range 0 50000)
      (lambda (_spec s)
        (let ((u (oracle-sampler-uniform s (fxmodulo s 31))))
          (and (flonum? u) (finite? u) (>= u 0.0) (< u 1.0))))
      trials: 30 seed: 30301)
    (cf-property 'choice-seed-bijective-in-base
      (gen-fixnum-range 1 50000)
      (lambda (_spec b)
        (let ((c1 (oracle-sampler-choice-seed b 3))
              (c2 (oracle-sampler-choice-seed (fx+ b 1) 3)))
          (not (= c1 c2))))
      trials: 30 seed: 30302))

  worker-setup: (lambda () #t)

  worker-step!:
  (lambda (_ctx tid k)
    (let* ((seed (fx+ 100 (fx* tid 17) k))
           (res  (oracle-sample-logits-ex '#(0.5 2.0 1.5 2.5) '#u8(1 1 1 1) '(1)
                   '((2 . 0.25)) 0.7 0.9 0.05 3 1.1 0.1 0.05 seed k 2 #t)))
      (cf-assert-true! "w-tok-range" (and (fx>= (vector-ref res 0) 0) (fx< (vector-ref res 0) 4)))
      (cf-assert-eq! "w-keep-blks" (oracle-spec-keep-blocks (fx+ tid k) 1 16)
        (fxquotient (fx+ tid k 16) 16))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((sp (cf-jint (cf-jref final-st "splitCount"))))
      (and (fx<= sp 0)
           (cf-rejects-error? (lambda () (oracle-splitk-gqa-combine '#(1.0 2.0) '#(#(1.0) #(2.0)) sp)))
           (cf-rejects-error?
             (lambda () (oracle-sample-logits-ex '#(1.0 2.0 3.0) '#u8(1) '() '() 0.5 1.0 0.0 0 1.0 0.0 0.0 1 0 0 #f)))
           (cf-rejects-error?
             (lambda () (oracle-sample-logits-ex '#(1.0 2.0) #f '() '() +nan.0 1.0 0.0 0 1.0 0.0 0.0 1 0 0 #f)))))))

(def (main . args)
  (conformance-funflow-main! CoreSpecSamplerOraclesSpec. args))
