;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Extracted Pure Plane-2 Cold-Q2_0_EMMU (10 B / 32 weights) Slab Codec,
;;; IEEE-754 Finiteness Predicates & 64-Bit Anti-u32 Identity Validator
;;; (`runtime/residency/lowbit-emmu-slab-codec.ss`, ADR-0123 x ADR-0124 Audit F4).
;;;
;;; Strictly ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`) and ZERO new
;;; C / Metal / CUDA lines. Transparently re-exported by
;;; `runtime/residency/lookahead-moe-routing-probe.ss`.

(import (only-in :tao3k/kontinuum/std/ops/hash-ops +fnv64-offset+ +u64-mask+ fnv64-mix-int-le)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u16-le!)
        (only-in :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
                 flonum->f32-bits
                 flonum->f16-bits
                 f16-bits->flonum)
        (only-in :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
                 fnv64-string)
        (only-in :tao3k/kontinuum/runtime/residency/gdn-cartridge-row-quant-codec
                 gdn-hex64
                 gdn-fnv64-f32vector
                 gdn-fnv64-u8vector
                 gdn-u32-low
                 quantize-rows-q8))

(export +emmu-dtype-q4-0+
        +emmu-dtype-q2-0-emmu+
        +emmu-q4-0-block-bytes+
        +emmu-q2-0-block-bytes+
        +emmu-block-weights+
        (struct-out q2-0-emmu-slab)
        lookahead-f32-finite?
        lookahead-f32vector-finite?
        lookahead-auth-valid?
        pack-expert-q2-0-emmu
        verify-q2-0-emmu-slab
        warmup-dequant-q2-0-emmu->f32!
        warmup-repack-q2-0-emmu->q8)

(def +emmu-dtype-q4-0+        0)
(def +emmu-dtype-q2-0-emmu+   1)
(def +emmu-q4-0-block-bytes+ 18)
(def +emmu-q2-0-block-bytes+ 10)
(def +emmu-block-weights+    32)

(def +q2-fnv64-offset+ +fnv64-offset+)
(def +q2-fnv64-mask+   +u64-mask+)

(def (%fnv64-mix-u64 (h : :integer) (v : :integer)) => :integer
  (:- (fnv64-mix-int-le h v) :integer))

(def (%valid-id-fields? domain-tag policy-seal model-id) => :boolean
  (and (integer? domain-tag) (> domain-tag 0) (<= domain-tag +q2-fnv64-mask+)
       (string? policy-seal) (fx> (string-length policy-seal) 0)
       (string? model-id) (fx> (string-length model-id) 0)))

(def (lookahead-auth-valid? exp-domain act-domain exp-policy act-policy exp-model act-model)
  (cond
   ((not (and (%valid-id-fields? exp-domain exp-policy exp-model)
              (%valid-id-fields? act-domain act-policy act-model)))
    (values #f "invalid-or-zero-identity"))
   ((not (= exp-domain act-domain))
    (if (= (gdn-u32-low exp-domain) (gdn-u32-low act-domain))
      (values #f "domain-tag-u32-collision-rejected")
      (values #f "domain-tag-mismatch")))
   ((not (equal? exp-policy act-policy)) (values #f "policy-seal-mismatch"))
   ((not (equal? exp-model act-model))   (values #f "model-id-mismatch"))
   (else                                 (values #t "ok"))))

;; Exact IEEE-754 binary32 exponent check (`exp8 == #xFF` catches NaN and +/-Inf).
(def (lookahead-f32-finite? (v : :flonum)) => :boolean
  (let* ((bits (flonum->f32-bits v))
         (exp8 (bitwise-and (arithmetic-shift bits -23) #xFF)))
    (not (= exp8 #xFF))))

(def (lookahead-f32vector-finite? (vec : :f32vector)) => :boolean
  (let ((n (f32vector-length vec)))
    (let lp ((i 0))
      (cond
       ((fx>= i n) #t)
       ((not (lookahead-f32-finite? (f32vector-ref vec i))) #f)
       (else (lp (fx+ i 1)))))))

;; On-chip `gpu-dtype-code = 1` (`Q2_0_EMMU`) block layout:
;;   - Bytes [0..1]: little-endian binary16 scale `d = max_abs / 3.0`
;;   - Bytes [2..9]: 8 bytes holding 32 unsigned 2-bit symmetric codes (`{-3,-1,+1,+3}*d`)
;;   Total = `10 B / 32 weights` vs `Q4_0 = 18 B / 32 weights` (`1.80x` smaller).
(defstruct q2-0-emmu-slab
  (layer expert-id rows cols n-blocks
   domain-tag policy-seal model-id dtype-code bytes-u8 seal-hex)
  final: #t)

(def (%compute-q2-slab-seal layer expert-id rows cols n-blocks
                            domain-tag policy-seal model-id bytes-u8)
  (let* ((h0 +q2-fnv64-offset+)
         (h1 (%fnv64-mix-u64 h0 layer))
         (h2 (%fnv64-mix-u64 h1 expert-id))
         (h3 (%fnv64-mix-u64 h2 rows))
         (h4 (%fnv64-mix-u64 h3 cols))
         (h5 (%fnv64-mix-u64 h4 n-blocks))
         (h6 (%fnv64-mix-u64 h5 domain-tag))
         (h7 (%fnv64-mix-u64 h6 (fnv64-string policy-seal)))
         (h8 (%fnv64-mix-u64 h7 (fnv64-string model-id)))
         (h9 (%fnv64-mix-u64 h8 +emmu-dtype-q2-0-emmu+)))
    (gdn-hex64 (gdn-fnv64-u8vector h9 bytes-u8))))

(def (%quantize-q2-sym-code (x : :flonum) (inv-d : :flonum)) => :fixnum
  (let ((q (* x inv-d)))
    (cond ((< q -2.0) 0) ((< q 0.0) 1) ((< q 2.0) 2) (else 3))))

(def (%dequant-q2-sym-level (code : :fixnum)) => :flonum
  (cond ((fx= code 0) -3.0) ((fx= code 1) -1.0) ((fx= code 2) 1.0) (else 3.0)))

(def (pack-expert-q2-0-emmu (layer : :fixnum) (expert-id : :fixnum)
                            (rows : :fixnum) (cols : :fixnum)
                            (weights-f32 : :f32vector)
                            (domain-tag : :integer) (policy-seal : :string) (model-id : :string))
  (let ((total (fx* rows cols)))
    (cond
     ((not (%valid-id-fields? domain-tag policy-seal model-id))
      (values #f 403 "invalid-identity-fields"))
     ((or (fx< layer 0) (fx< expert-id 0) (fx<= rows 0) (fx<= cols 0)
          (not (fx= (f32vector-length weights-f32) total))
          (not (fx= (fxmodulo total +emmu-block-weights+) 0)))
      (values #f 400 "invalid-q2-slab-shape"))
     ((not (lookahead-f32vector-finite? weights-f32))
      (values #f 422 "non-finite-q2-weights"))
     (else
      (let* ((nb  (fxquotient total +emmu-block-weights+))
             (buf (make-u8vector (fx* nb +emmu-q2-0-block-bytes+) 0)))
        (let blk-lp ((b 0))
          (if (fx>= b nb)
            (values #t 200
                    (make-q2-0-emmu-slab
                      layer expert-id rows cols nb
                      domain-tag policy-seal model-id +emmu-dtype-q2-0-emmu+ buf
                      (%compute-q2-slab-seal layer expert-id rows cols nb
                                             domain-tag policy-seal model-id buf)))
            (let* ((wbase (fx* b +emmu-block-weights+))
                   (obase (fx* b +emmu-q2-0-block-bytes+))
                   (mabs  (let m-lp ((j 0) (mx 0.0))
                            (if (fx>= j +emmu-block-weights+) mx
                              (let ((a (abs (f32vector-ref weights-f32 (fx+ wbase j)))))
                                (m-lp (fx+ j 1) (if (> a mx) a mx))))))
                   (d-raw (/ mabs 3.0))
                   (h16   (if (> d-raw 0.0) (flonum->f16-bits d-raw) 0))
                   (d-f16 (f16-bits->flonum h16))
                   (inv-d (if (> d-f16 0.0) (/ 1.0 d-f16) 0.0)))
              (u8-put-u16-le! buf obase h16)
              (let byte-lp ((k 0))
                (when (fx< k 8)
                  (let* ((j0 (fx+ wbase (fx* k 4)))
                         (c0 (%quantize-q2-sym-code (f32vector-ref weights-f32 j0) inv-d))
                         (c1 (%quantize-q2-sym-code (f32vector-ref weights-f32 (fx+ j0 1)) inv-d))
                         (c2 (%quantize-q2-sym-code (f32vector-ref weights-f32 (fx+ j0 2)) inv-d))
                         (c3 (%quantize-q2-sym-code (f32vector-ref weights-f32 (fx+ j0 3)) inv-d)))
                    (u8vector-set! buf (fx+ obase (fx+ 2 k))
                                   (fxior c0 (fxarithmetic-shift-left c1 2)
                                          (fxarithmetic-shift-left c2 4)
                                          (fxarithmetic-shift-left c3 6)))
                    (byte-lp (fx+ k 1)))))
              (blk-lp (fx+ b 1))))))))))

(def (verify-q2-0-emmu-slab slab exp-domain exp-policy exp-model)
  (if (not (q2-0-emmu-slab? slab))
    (values #f 400 "not-a-q2-0-emmu-slab")
    (let-values (((auth-ok? auth-reason)
                  (lookahead-auth-valid?
                    exp-domain (q2-0-emmu-slab-domain-tag slab)
                    exp-policy (q2-0-emmu-slab-policy-seal slab)
                    exp-model  (q2-0-emmu-slab-model-id slab))))
      (if (not auth-ok?)
        (values #f 403 auth-reason)
        (let* ((rows (q2-0-emmu-slab-rows slab))
               (cols (q2-0-emmu-slab-cols slab))
               (nb   (q2-0-emmu-slab-n-blocks slab))
               (dc   (q2-0-emmu-slab-dtype-code slab))
               (buf  (q2-0-emmu-slab-bytes-u8 slab)))
          (cond
           ((not (and (fixnum? dc) (fx= dc +emmu-dtype-q2-0-emmu+)))
            (values #f 422 "q2-slab-dtype-tampered"))
           ((not (and (fixnum? rows) (fx> rows 0)
                      (fixnum? cols) (fx> cols 0)
                      (fixnum? nb) (fx> nb 0)
                      (= (* rows cols) (* nb +emmu-block-weights+))))
            (values #f 422 "q2-slab-dims-tampered"))
           ((not (and (u8vector? buf)
                      (fx= (u8vector-length buf) (fx* nb +emmu-q2-0-block-bytes+))))
            (values #f 422 "q2-slab-length-tampered"))
           ((equal? (%compute-q2-slab-seal
                      (q2-0-emmu-slab-layer slab) (q2-0-emmu-slab-expert-id slab)
                      rows cols nb
                      (q2-0-emmu-slab-domain-tag slab) (q2-0-emmu-slab-policy-seal slab)
                      (q2-0-emmu-slab-model-id slab) buf)
                    (q2-0-emmu-slab-seal-hex slab))
            (values #t 200 "ok"))
           (else
            (values #f 422 "q2-slab-fnv64-seal-mismatch"))))))))

(def (warmup-dequant-q2-0-emmu->f32! slab (out-f32 : :f32vector)
                                     exp-domain exp-policy exp-model)
  (let-values (((ok? code reason) (verify-q2-0-emmu-slab slab exp-domain exp-policy exp-model)))
    (if (not ok?)
      (values #f code reason)
      (let* ((nb (q2-0-emmu-slab-n-blocks slab))
             (total (fx* nb +emmu-block-weights+))
             (buf (q2-0-emmu-slab-bytes-u8 slab)))
        (if (not (fx= (f32vector-length out-f32) total))
          (values #f 400 "q2-dequant-output-dim-mismatch")
          (let ((stage (make-f32vector total 0.0)))
            (let blk-lp ((b 0))
              (if (fx>= b nb)
                (begin
                  (subf32vector-move! stage 0 total out-f32 0)
                  (values #t 200
                          (hash ("layer" (q2-0-emmu-slab-layer slab))
                                ("expert_id" (q2-0-emmu-slab-expert-id slab))
                                ("n_blocks" nb)
                                ("q2_bytes" (u8vector-length buf))
                                ("q4_equiv_bytes" (fx* nb +emmu-q4-0-block-bytes+))
                                ("warm_f32_bytes" (fx* total 4)))))
                (let* ((obase (fx* b +emmu-q2-0-block-bytes+))
                       (wbase (fx* b +emmu-block-weights+))
                       (h16   (fxior (u8vector-ref buf obase)
                                     (fxarithmetic-shift-left (u8vector-ref buf (fx+ obase 1)) 8))))
                  (if (fx= (fxand (fxarithmetic-shift-right h16 10) #x1F) #x1F)
                    (values #f 422 "q2-slab-non-finite-fp16-scale")
                    (let ((d (f16-bits->flonum h16)))
                      (let byte-lp ((k 0))
                        (when (fx< k 8)
                          (let ((pk (u8vector-ref buf (fx+ obase (fx+ 2 k))))
                                (j0 (fx+ wbase (fx* k 4))))
                            (f32vector-set! stage j0 (* d (%dequant-q2-sym-level (fxand pk 3))))
                            (f32vector-set! stage (fx+ j0 1) (* d (%dequant-q2-sym-level (fxand (fxarithmetic-shift-right pk 2) 3))))
                            (f32vector-set! stage (fx+ j0 2) (* d (%dequant-q2-sym-level (fxand (fxarithmetic-shift-right pk 4) 3))))
                            (f32vector-set! stage (fx+ j0 3) (* d (%dequant-q2-sym-level (fxand (fxarithmetic-shift-right pk 6) 3))))
                            (byte-lp (fx+ k 1)))))
                      (blk-lp (fx+ b 1)))))))))))))

(def (warmup-repack-q2-0-emmu->q8 slab exp-domain exp-policy exp-model)
  (let-values (((ok? code reason) (verify-q2-0-emmu-slab slab exp-domain exp-policy exp-model)))
    (if (not ok?)
      (values #f code reason)
      (let* ((rows (q2-0-emmu-slab-rows slab)) (cols (q2-0-emmu-slab-cols slab))
             (tmp  (make-f32vector (fx* rows cols) 0.0)))
        (let-values (((dok? dcode drep) (warmup-dequant-q2-0-emmu->f32! slab tmp exp-domain exp-policy exp-model)))
          (if (not dok?)
            (values #f dcode drep)
            (let-values (((q-u8 sc-f32) (quantize-rows-q8 tmp rows cols)))
              (values #t 200
                      (hash ("layer" (q2-0-emmu-slab-layer slab))
                            ("expert_id" (q2-0-emmu-slab-expert-id slab))
                            ("rows" rows) ("cols" cols)
                            ("n_blocks" (q2-0-emmu-slab-n-blocks slab))
                            ("q2_bytes" (u8vector-length (q2-0-emmu-slab-bytes-u8 slab)))
                            ("warm_f32_bytes" (fx* rows (fx* cols 4)))
                            ("warm_q8_bytes" (+ (u8vector-length q-u8) (fx* rows 4)))
                            ("q8_u8" q-u8) ("scales_f32" sc-f32) ("f32_ref" tmp)
                            ("q8_seal_hex"
                             (gdn-hex64
                               (gdn-fnv64-f32vector
                                 (gdn-fnv64-u8vector +q2-fnv64-offset+ q-u8) sc-f32))))))))))))
