;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `models/oracles/frontier-tiered-and-cuda-oracles.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/models/oracles/frontier-tiered-and-cuda-oracles)

(include "conformance-funflow-runner.ss")

(def (%u8->hex u)
  (let* ((hex "0123456789abcdef")
         (n (u8vector-length u))
         (out (make-string (fx* n 2))))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((b (u8vector-ref u i)))
          (string-set! out (fx* i 2) (string-ref hex (fxarithmetic-shift-right b 4)))
          (string-set! out (fx+ (fx* i 2) 1) (string-ref hex (fxand b #xf))))
        (lp (fx+ i 1))))
    out))

(def (%str->u8 s)
  (let* ((n (string-length s))
         (u (make-u8vector n 0)))
    (let lp ((i 0))
      (when (fx< i n)
        (u8vector-set! u i (char->integer (string-ref s i)))
        (lp (fx+ i 1))))
    u))

(.def (FrontierTieredAndCudaOracleSpec. @ ConformanceFunflowSpec.)
  target-name:          "frontier-tiered-and-cuda-oracle-contract-safety"
  source-path:          "models/oracles/frontier-tiered-and-cuda-oracles.ss"
  boundary-probe-id:    "frontier-tiered-and-cuda-oracle-contract-safety:sha256-mxfp4-fp8-tier3-split8-and-gdn-bounds"
  concurrency-probe-id: "frontier-tiered-and-cuda-oracle-contract-safety:concurrent-8thread-sha256-tier3-and-mla-storm"
  attack-probe-id:      "frontier-tiered-and-cuda-oracle-contract-safety:attack:negative-kv-len-sign-cancelled-gdn-or-zero-mask-audit-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let ((kv (cf-jint (cf-jref st "kvLen")))
          (pf (cf-jint (cf-jref st "prefixLen")))
          (rl (cf-jint (cf-jref st "releasedTrailing")))
          (tt (cf-jint (cf-jref st "totalAllocated")))
          (dk (cf-jint (cf-jref st "dK")))
          (dv (cf-jint (cf-jref st "dV")))
          (q8 (cf-jbool (cf-jref st "gdnQ8Allowed")))
          (r0 (cf-jbool (cf-jref st "req0Ulp"))))
      (cf-assert-true! "trace-kv-nonneg" (fx>= kv 0))
      (cf-assert-eq! "trace-conservation" (fx+ pf rl) tt)
      (cf-assert-true! "trace-dims-pos" (and (fx> dk 0) (fx> dv 0)))
      (cf-assert-true! "trace-audit-blocks-q8" (not (and r0 q8)))
      ;; Replay Split-8 partition
      (let ((parts (oracle-cuda-splitk-mla-partition kv)))
        (cf-assert-eq! "trace-splits-8" (vector-length parts) +oracle-cu-mla-splits+)
        (let ((cov (let lp ((i 0) (s 0))
                     (if (fx>= i (vector-length parts)) s
                       (let ((iv (vector-ref parts i)))
                         (lp (fx+ i 1) (fx+ s (fx- (cdr iv) (car iv)))))))))
          (cf-assert-eq! "trace-mla-exact-cover" cov kv)))
      ;; Replay Tier-3 zero-leak conservation
      (let* ((vlen (fx+ pf 1 rl))
             (bids (make-vector vlen -1)))
        (let lp1 ((i 0))
          (when (fx< i pf) (vector-set! bids i i) (lp1 (fx+ i 1))))
        (let lp2 ((j 0))
          (when (fx< j rl) (vector-set! bids (fx+ pf 1 j) (fx+ 100 j)) (lp2 (fx+ j 1))))
        (let-values (((p-out r-out t-out) (oracle-tier3-assemble-prefix-and-leaks bids vlen)))
          (cf-assert-eq! "trace-tier3-p" p-out pf)
          (cf-assert-eq! "trace-tier3-r" r-out rl)
          (cf-assert-eq! "trace-tier3-t" t-out tt)))
      ;; Replay GDN Q8_0 head bytes & audit-gate
      (cf-assert-true! "trace-gdn-bytes-pos" (> (oracle-cuda-gdn-q8-head-bytes dk dv) 0))
      (let ((flags (if r0 3 2)))
        (cf-assert-eq! "trace-gdn-allowed" (oracle-cuda-gdn-q8-allowed? flags #f 1 2) q8))))

  boundary-check!:
  (lambda ()
    ;; 1. FIPS 180-4 SHA-256 test vectors + explicit length bounds
    (cf-assert-eq! "sha256-empty"
      (%u8->hex (oracle-sha256-u8vector (make-u8vector 0 0)))
      "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    (cf-assert-eq! "sha256-abc"
      (%u8->hex (oracle-sha256-u8vector (%str->u8 "abc")))
      "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    (cf-assert-eq! "sha256-prefix-3"
      (%u8->hex (oracle-sha256-u8vector (%str->u8 "abcdef") 3))
      "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    ;; Multi-block (>55 byte) message hits rem==0 and pad loop boundaries
    (let ((m55 (make-u8vector 55 #x61))
          (m56 (make-u8vector 56 #x61)))
      (cf-assert-eq! "sha256-55-len" (u8vector-length (oracle-sha256-u8vector m55)) 32)
      (cf-assert-eq! "sha256-56-len" (u8vector-length (oracle-sha256-u8vector m56)) 32)
      (cf-assert-true! "sha256-55-56-diff"
        (not (string=? (%u8->hex (oracle-sha256-u8vector m55))
                       (%u8->hex (oracle-sha256-u8vector m56))))))
    (cf-assert-true! "sha256-reject-neg2"
      (cf-rejects-error? (lambda () (oracle-sha256-u8vector (%str->u8 "abc") -2))))
    (cf-assert-true! "sha256-reject-oob-len"
      (cf-rejects-error? (lambda () (oracle-sha256-u8vector (%str->u8 "abc") 4))))

    ;; 2. ceil-div, MXFP4 pair span bounds, FP8 2D weight_block_size parser
    (cf-assert-eq! "ceil-div-0" (oracle-ceil-div-u32 0 8) 0)
    (cf-assert-eq! "ceil-div-d0" (oracle-ceil-div-u32 10 0) 0)
    (cf-assert-eq! "ceil-div-17-8" (oracle-ceil-div-u32 17 8) 3)
    (cf-assert-eq! "mxfp4-valid" (oracle-mxfp4-pair-valid? 0 128 256 0 8 16 4 64) #t)
    (cf-assert-eq! "mxfp4-unaligned-cols" (oracle-mxfp4-pair-valid? 0 60 256 0 4 16 4 30) #f)
    (cf-assert-eq! "mxfp4-oob-span" (oracle-mxfp4-pair-valid? 0 128 64 0 8 16 4 64) #f)
    (cf-assert-eq! "mxfp4-neg-b0" (oracle-mxfp4-pair-valid? -1 127 256 0 8 16 4 64) #f)
    (cf-assert-eq! "fp8-parse-ok" (oracle-parse-fp8-block-size "{\"weight_block_size\": [ 128 , 128 ]}") '(128 . 128))
    (cf-assert-eq! "fp8-parse-ws" (oracle-parse-fp8-block-size "\t\n{\"weight_block_size\" :\r\n [64, 32] }") '(64 . 32))
    (cf-assert-eq! "fp8-parse-missing" (oracle-parse-fp8-block-size "{}") #f)
    (cf-assert-eq! "fp8-parse-no-colon" (oracle-parse-fp8-block-size "\"weight_block_size\" [128,128]") #f)
    (cf-assert-eq! "fp8-parse-no-lbrack" (oracle-parse-fp8-block-size "\"weight_block_size\": 128") #f)
    (cf-assert-eq! "fp8-parse-zero" (oracle-parse-fp8-block-size "\"weight_block_size\": [0, 128]") #f)
    (cf-assert-eq! "fp8-parse-overflow" (oracle-parse-fp8-block-size "\"weight_block_size\": [65537, 128]") #f)
    (cf-assert-eq! "fp8-parse-no-comma" (oracle-parse-fp8-block-size "\"weight_block_size\": [128 128]") #f)
    (cf-assert-eq! "fp8-parse-bad-bc" (oracle-parse-fp8-block-size "\"weight_block_size\": [128, 0]") #f)
    (cf-assert-eq! "fp8-parse-no-rbrack" (oracle-parse-fp8-block-size "\"weight_block_size\": [128, 128") #f)

    ;; 3. Tier-3 zero-leak conservation & hardened bounds
    (let-values (((p r t) (oracle-tier3-assemble-prefix-and-leaks '#(10 11 -1 12 -1 13) 6)))
      (cf-assert-eq! "tier3-p" p 2)
      (cf-assert-eq! "tier3-r" r 2)
      (cf-assert-eq! "tier3-t" t 4))
    (let-values (((p r t) (oracle-tier3-assemble-prefix-and-leaks '#(10 11 12) 2)))
      (cf-assert-eq! "tier3-cap-p" p 2)
      (cf-assert-eq! "tier3-cap-r" r 1)
      (cf-assert-eq! "tier3-cap-t" t 3))
    (cf-assert-true! "tier3-reject-neg-max"
      (cf-rejects-error? (lambda () (oracle-tier3-assemble-prefix-and-leaks '#(1 2) -1))))
    (cf-assert-true! "tier3-reject-nonfixnum"
      (cf-rejects-error? (lambda () (oracle-tier3-assemble-prefix-and-leaks '#(1 "bad") 2))))

    ;; 4. Split-8 Flash-MLA partition & SMEM constants
    (cf-assert-true! "smem-fits-limit" (fx<= +oracle-cu-splitk-mla-smem-bytes+ +oracle-cuda-smem-limit-bytes+))
    (let ((p0 (oracle-cuda-splitk-mla-partition 0))
          (p13 (oracle-cuda-splitk-mla-partition 13)))
      (cf-assert-eq! "mla-0-first" (vector-ref p0 0) '(0 . 0))
      (cf-assert-eq! "mla-13-first" (vector-ref p13 0) '(0 . 2))
      (cf-assert-eq! "mla-13-last" (vector-ref p13 7) '(13 . 13)))
    (cf-assert-true! "mla-reject-neg-kv"
      (cf-rejects-error? (lambda () (oracle-cuda-splitk-mla-partition -5))))

    ;; 5. GDN Q8_0 sign-cancellation fix & audit-mask overlap fix
    (cf-assert-eq! "gdn-64x64" (oracle-cuda-gdn-q8-head-bytes 64 64) 4352)
    (cf-assert-eq! "gdn-unaligned" (oracle-cuda-gdn-q8-head-bytes 7 7) 0)
    (cf-assert-eq! "gdn-neg-sign-cancel-blocked" (oracle-cuda-gdn-q8-head-bytes -32 -32) 0)
    (cf-assert-eq! "gdn-neg-dk-blocked" (oracle-cuda-gdn-q8-head-bytes -32 32) 0)
    (cf-assert-eq! "gdn-q8-allowed-fast" (oracle-cuda-gdn-q8-allowed? 2 #f 1 2) #t)
    (cf-assert-eq! "gdn-q8-blocked-det" (oracle-cuda-gdn-q8-allowed? 2 #t 1 2) #f)
    (cf-assert-eq! "gdn-q8-blocked-req0" (oracle-cuda-gdn-q8-allowed? 3 #f 1 2) #f)
    (cf-assert-eq! "gdn-q8-blocked-zero-req0-mask" (oracle-cuda-gdn-q8-allowed? 2 #f 0 2) #f)
    (cf-assert-eq! "gdn-q8-blocked-overlap-mask" (oracle-cuda-gdn-q8-allowed? 2 #f 2 2) #f)
    (cf-assert-eq! "gdn-q8-blocked-neg-flags" (oracle-cuda-gdn-q8-allowed? -2 #f 1 2) #f))

  properties:
  (list
    (cf-property 'split8-mla-partition-exact-disjoint-cover
      (gen-fixnum-range 0 256)
      (lambda (_spec kv)
        (let ((v (oracle-cuda-splitk-mla-partition kv)))
          (let lp ((i 0) (cursor 0) (ok #t))
            (if (fx>= i (vector-length v))
              (and ok (fx= cursor kv))
              (let* ((iv (vector-ref v i))
                     (a (car iv))
                     (b (cdr iv)))
                (lp (fx+ i 1) b
                    (and ok (fx>= a 0) (fx<= a b) (fx<= b kv)
                         (if (fx< a b) (fx= a cursor) (fx= b kv)))))))))
      trials: 32 seed: 32301)
    (cf-property 'gdn-negative-dims-always-zero-bytes
      (gen-fixnum-range 1 64)
      (lambda (_spec d)
        (and (= (oracle-cuda-gdn-q8-head-bytes (- d) (- d)) 0)
             (= (oracle-cuda-gdn-q8-head-bytes (- d) 32) 0)
             (= (oracle-cuda-gdn-q8-head-bytes 32 (- d)) 0)))
      trials: 16 seed: 32302))

  worker-setup: (lambda () #t)

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((kv (fx+ (fx* tid 13) iter))
           (parts (oracle-cuda-splitk-mla-partition kv))
           (h (oracle-sha256-u8vector (%str->u8 (string-append "w" (number->string tid) "-" (number->string iter))))))
      (cf-assert-eq! "smp-sha-32" (u8vector-length h) 32)
      (cf-assert-eq! "smp-splits-8" (vector-length parts) 8)
      (cf-assert-eq! "smp-gdn-ok" (oracle-cuda-gdn-q8-head-bytes 32 64) 2176)))

  attack-check!:
  (lambda (final-st _doc)
    (let ((kv (cf-jint (cf-jref final-st "kvLen")))
          (dk (cf-jint (cf-jref final-st "dK")))
          (dv (cf-jint (cf-jref final-st "dV")))
          (q8 (cf-jbool (cf-jref final-st "gdnQ8Allowed")))
          (r0 (cf-jbool (cf-jref final-st "req0Ulp")))
          (us (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx< kv 0) (fx<= dk 0) (fx<= dv 0) (and r0 q8))
        (cf-assert-true! "attack-rejects-neg-kv"
          (cf-rejects-error? (lambda () (oracle-cuda-splitk-mla-partition kv))))
        (cf-assert-eq! "attack-blocks-sign-cancel" (oracle-cuda-gdn-q8-head-bytes dk dv) 0)
        (cf-assert-eq! "attack-blocks-audit-q8" (oracle-cuda-gdn-q8-allowed? 3 #f 1 2) #f)
        (error "REJECTED_FRONTIER_CUDA_ORACLE_ATTACK" kv dk dv r0 q8)))))

(def (main . args)
  (conformance-funflow-main! FrontierTieredAndCudaOracleSpec. args))
