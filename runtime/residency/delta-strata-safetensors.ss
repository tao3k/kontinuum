;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Gerbil-Scheme HuggingFace/PEFT `safetensors` Hot-Loader & Live FP32
;;; Low-Rank Executor for Unified Quantized Delta-Strata
;;; (`runtime/residency/delta-strata-safetensors.ss`, ADR-0099 Red-Line 3).
;;;
;;; Strict Zero-C Guarantee:
;;;   - ZERO new C / Metal / CUDA lines; ZERO `server/` imports.
;;;   - Parses & writes standard binary `safetensors` files (`[u64-le hlen][JSON][payload]`)
;;;     using `:std/encoding/json` (ZERO manual JSON string formatting!).
;;;   - Decodes IEEE-754 `F32` (exact bit-for-bit) and `F16` (`binary16` normal,
;;;     subnormal, signed zero) weights directly into flat `:f32vector` tensors.
;;;   - Anti-spoof security: independently computes Frobenius norm upper bound
;;;     `||A||_F * ||B||_F * |scale|` directly from loaded tensor weights so
;;;     malicious `__metadata__.norm_bps` cannot bypass the FP16 AMX norm cap!

(import :std/encoding/json
        :std/sync/atomic
        :clan/poo/object
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-ref-u16-le u8-ref-u64-le u8-put-u16-le! u8-put-u32-le! u8-put-u64-le!)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops l2-norm-sq-f32)
        :tao3k/kontinuum/runtime/residency/quantized-delta-strata
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-storage-read-file-u8vector host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-write-subu8vector!))

(export f32-bits->flonum
        flonum->f32-bits
        f16-bits->flonum
        flonum->f16-bits
        compute-delta-frobenius-norm-bps
        write-lora-safetensors!
        load-lora-safetensors
        hot-load-lora-safetensors!
        apply-delta-stratum-row-f32!
        apply-composed-deltas-row-f32!
        apply-composed-deltas-batch-f32!
        delta-strata-tmp-cleanup-fault-count
        reset-delta-strata-tmp-cleanup-fault-count! delta-strata-safetensors-fault-count reset-delta-strata-safetensors-fault-count!)
(def *delta-strata-safetensors-fault-count* (make-atomic-fxbox 0)) (def (delta-strata-safetensors-fault-count) => :fixnum (atomic-fxbox-ref *delta-strata-safetensors-fault-count* (memory-order acquire))) (def (reset-delta-strata-safetensors-fault-count!) => :void (atomic-fxbox-set! *delta-strata-safetensors-fault-count* 0 (memory-order release)) (void)) (def (%delta-strata-safetensors-record-fault-mv-io-err! _e) (atomic-fxbox-fetch-add! *delta-strata-safetensors-fault-count* 1 (memory-order relaxed)) (values #f 'io-or-parse-error))

(def +max-safetensors-header-bytes+ (* 16 1024 1024))

(def %st-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

;; Exact IEEE-754 binary32 little-endian encode/decode via Gambit typed vector math.
(def (f32-bits->flonum (bits : :integer)) => :flonum
  (let* ((sign (if (not (= (bitwise-and bits #x80000000) 0)) -1.0 1.0))
         (exp  (bitwise-and (arithmetic-shift bits -23) #xFF))
         (frac (bitwise-and bits #x7FFFFF)))
    (cond
     ((= exp 0)
      (if (= frac 0)
        (* sign 0.0)
        (* sign (exact->inexact frac) (expt 2.0 -149.0))))
     ((= exp 255)
      (if (= frac 0) (* sign +inf.0) +nan.0))
     (else
      (* sign (+ 1.0 (/ (exact->inexact frac) 8388608.0))
         (expt 2.0 (exact->inexact (- exp 127))))))))

;; Native IEEE-754 single-precision bit extraction (`ADR-0135`, `REQ-CONV-4`):
;; eliminates per-float `fllog`/`expt` transcendentals for all 7 runtime/server
;; callers while canonicalizing any NaN payload to quiet NaN `#x7FC00000`.
(def (flonum->f32-bits (v : :flonum)) => :integer
  (if (flnan? v)
    #x7FC00000
    (##flonum->ieee754-32 v)))

;; Exact IEEE-754 binary16 (F16) decode/encode (normal, subnormal, zero, signed).
(def (f16-bits->flonum (h : :fixnum)) => :flonum
  (let* ((sign (if (not (fx= (fxand h #x8000) 0)) -1.0 1.0))
         (exp  (fxand (fxarithmetic-shift-right h 10) #x1F))
         (frac (fxand h #x03FF)))
    (cond
     ((fx= exp 0)
      (if (fx= frac 0)
        (* sign 0.0)
        (* sign (exact->inexact frac) (expt 2.0 -24.0))))
     ((fx= exp 31)
      (if (fx= frac 0) (* sign +inf.0) +nan.0))
     (else
      (* sign (+ 1.0 (/ (exact->inexact frac) 1024.0))
         (expt 2.0 (exact->inexact (- exp 15))))))))

(def (flonum->f16-bits (v : :flonum)) => :fixnum
  (let* ((b    (flonum->f32-bits v))
         (sign (arithmetic-shift (bitwise-and b #x80000000) -16))
         (exp  (- (bitwise-and (arithmetic-shift b -23) #xFF) 127))
         (frac (bitwise-and b #x7FFFFF)))
    (cond
     ((fl= v 0.0) sign)
     ((< exp -24) sign)
     ((< exp -14)
      (let* ((m   (bitwise-ior frac #x800000))
             (sh  (- -14 exp))
             (sub (arithmetic-shift m (- (+ sh 13)))))
        (bitwise-ior sign (bitwise-and sub #x03FF))))
     ((> exp 15) (bitwise-ior sign #x7C00))
     (else
      (let* ((rfrac (arithmetic-shift (+ frac #x1000) -13)))
        (if (>= rfrac #x0400)
          (bitwise-ior sign (arithmetic-shift (+ exp 16) 10))
          (bitwise-ior sign (arithmetic-shift (+ exp 15) 10) rfrac)))))))

(def (%read-u64-le (u8 : :u8vector) (off : :fixnum)) => :integer (:- (u8-ref-u64-le u8 off) :integer))
(def (%write-u64-le! (u8 : :u8vector) (off : :fixnum) (val : :integer)) (u8-put-u64-le! u8 off val))

(def (%decode-tensor-f32 (buf : :u8vector) (start : :integer) (count : :fixnum) (dtype : :string))
  (let ((out (make-f32vector count 0.0)))
    (cond
     ((equal? dtype "F32")
      (let lp ((i 0))
        (when (fx< i count)
          (let* ((p  (+ start (* i 4)))
                 (b0 (u8vector-ref buf p))
                 (b1 (u8vector-ref buf (+ p 1)))
                 (b2 (u8vector-ref buf (+ p 2)))
                 (b3 (u8vector-ref buf (+ p 3)))
                 (w  (bitwise-ior b0 (arithmetic-shift b1 8)
                                  (arithmetic-shift b2 16) (arithmetic-shift b3 24))))
            (f32vector-set! out i (f32-bits->flonum w))
            (lp (fx+ i 1)))))
      out)
     ((equal? dtype "F16")
      (let lp ((i 0))
        (when (fx< i count)
          (f32vector-set! out i (f16-bits->flonum (u8-ref-u16-le buf (fx+ start (fx* i 2)))))
          (lp (fx+ i 1))))
      out)
     (else #f))))

(def (%f32-frobenius (v : :f32vector)) => :flonum
  (flsqrt (l2-norm-sq-f32 v 0 v 0 (f32vector-length v))))

;; Conservative upper bound on spectral norm `||scale * B * A||_2 <= |scale| * ||B||_F * ||A||_F`
;; quantized to basis points (1.0 = 1000 bps for compact norm-cap budgeting).
(def (compute-delta-frobenius-norm-bps (a-f32 : :f32vector)
                                       (b-f32 : :f32vector)
                                       (scale-f32 : :flonum)) => :integer
  (let* ((prod (fl* (flabs scale-f32) (fl* (%f32-frobenius a-f32) (%f32-frobenius b-f32)))))
    (if (or (flnan? prod) (flinfinite? prod))
      1000000000
      (inexact->exact (flceiling (fl* prod 1000.0))))))

;; Write a spec-compliant HuggingFace / PEFT `.safetensors` LoRA adapter file (`F32` or `F16`).
(def (write-lora-safetensors! (path : :string)
                              (a-name : :string) (a-f32 : :f32vector) (rank : :fixnum) (d-in : :fixnum)
                              (b-name : :string) (b-f32 : :f32vector) (d-out : :fixnum)
                              dtype: (dtype "F32")
                              alpha: (alpha 1.0)
                              role: (role 'task-skill)
                              layer: (layer 0)
                              target-module: (tmod "mlp.gate_proj")
                              meta-norm-bps: (meta-nbps #f))
  (let* ((f16?   (equal? dtype "F16"))
         (esz    (if f16? 2 4))
         (a-cnt  (* rank d-in))
         (b-cnt  (* d-out rank))
         (a-len  (* a-cnt esz))
         (b-len  (* b-cnt esz))
         (meta   (hash ("alpha" (number->string alpha))
                       ("role"  (symbol->string role))
                       ("layer" (number->string layer))
                       ("target_module" tmod)))
         (_      (when (integer? meta-nbps)
                   (hash-put! meta "norm_bps" (number->string meta-nbps))))
         (hdr    (let ((h (make-hash-table)))
                   (hash-put! h "__metadata__" meta)
                   (hash-put! h a-name (hash ("dtype" dtype)
                                             ("shape" (list rank d-in))
                                             ("data_offsets" (list 0 a-len))))
                   (hash-put! h b-name (hash ("dtype" dtype)
                                             ("shape" (list d-out rank))
                                             ("data_offsets" (list a-len (+ a-len b-len)))))
                   h))
         (hbytes (let ((sp (open-output-string)))
                   (write-json sp hdr)
                   (string->bytes (get-output-string sp))))
         (hlen   (u8vector-length hbytes))
         (out    (make-u8vector (+ 8 hlen a-len b-len) 0)))
    (%write-u64-le! out 0 hlen)
    (subu8vector-move! hbytes 0 hlen out 8)
    (let ((pbase (+ 8 hlen)))
      (let ((encode! (lambda (src cnt off)
                       (let lp ((i 0))
                         (when (fx< i cnt)
                           (let ((v (f32vector-ref src i)))
                             (if f16?
                               (u8-put-u16-le! out (+ off (* i 2)) (flonum->f16-bits v))
                               (u8-put-u32-le! out (+ off (* i 4)) (flonum->f32-bits v))))
                           (lp (fx+ i 1)))))))
        (encode! a-f32 a-cnt pbase)
        (encode! b-f32 b-cnt (+ pbase a-len))))
    (%st-write-atomic-bytes! path out)
    (u8vector-length out)))

(def %st-atomic-seq-b (make-atomic-fxbox 0))

(def (%st-f32vec-all-finite? (v : :f32vector)) => :boolean
  (let ((n (f32vector-length v)))
    (let lp ((i 0))
      (cond ((fx>= i n) #t)
            ((flfinite? (f32vector-ref v i)) (lp (fx+ i 1)))
            (else #f)))))

(def %delta-strata-tmp-cleanup-faults (make-atomic-fxbox 0))
(def (delta-strata-tmp-cleanup-fault-count) => :fixnum
  (atomic-fxbox-ref %delta-strata-tmp-cleanup-faults (memory-order acquire)))
(def (reset-delta-strata-tmp-cleanup-fault-count!) => :void
  (atomic-fxbox-set! %delta-strata-tmp-cleanup-faults 0 (memory-order release)) (void))

(def (%st-write-atomic-bytes! (path : :string) (out : :u8vector)) => :void
  (let* ((seq (fx+ 1 (atomic-fxbox-fetch-add! %st-atomic-seq-b 1 'acquire-release)))
         (tmp (string-append path ".st." (number->string (host-process-current-pid)) "."
                             (number->string seq) ".tmp"))
         (renamed? #f))
    (try
      (host-storage-call-with-output-file (list path: tmp create: 'maybe truncate: #t)
        (lambda (port)
          (host-port-write-subu8vector! out 0 (u8vector-length out) port)
          (force-output port)))
      (host-storage-rename-file tmp path)
      (set! renamed? #t)
      (finally
        (unless renamed?
          (with-catch
            (lambda (_e)
              (atomic-fxbox-fetch-add! %delta-strata-tmp-cleanup-faults 1 (memory-order relaxed))
              (void))
            (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp)))))))))

(def (%ends-with? (s : :string) (sfx : :string)) => :boolean
  (let ((sl (string-length s)) (xl (string-length sfx)))
    (if (fx< sl xl)
      #f
      (let ((base (fx- sl xl)))
        (let lp ((i 0))
          (cond ((fx>= i xl) #t)
                ((char=? (string-ref s (fx+ base i)) (string-ref sfx i)) (lp (fx+ i 1)))
                (else #f)))))))

;; Fail-closed loader for HuggingFace/PEFT `.safetensors` LoRA files (`F32` / `F16`).
;; Returns `(values #t delta-stratum)` or `(values #f error-symbol)`.
(def (load-lora-safetensors (path : :string) (did : :symbol) (domain-tag : :integer)
                            role: (role-override #f)
                            alpha-override: (alpha-ovr #f)
                            scale-override: (scale-ovr #f)
                            parents: (pars '()))
  (with-catch
    %delta-strata-safetensors-record-fault-mv-io-err!
    (lambda ()
      (if (not (and (integer? domain-tag) (> domain-tag 0)))
        (values #f 'invalid-domain-tag)
        (let* ((buf  (host-storage-read-file-u8vector path))
               (flen (u8vector-length buf)))
        (if (< flen 8)
          (values #f 'truncated-header-len)
          (let ((hlen (%read-u64-le buf 0)))
            (if (or (= hlen 0)
                    (> hlen +max-safetensors-header-bytes+)
                    (> (+ 8 hlen) flen))
              (values #f 'invalid-header-len)
              (let* ((hstr (bytes->string (subu8vector buf 8 (+ 8 hlen))))
                     (hdr  (read-json (open-input-string hstr) %st-json-read-opts)))
                (if (not (hash-table? hdr))
                  (values #f 'invalid-json-header)
                  (let* ((meta (hash-get hdr "__metadata__"))
                         (ks   (filter (lambda (k) (not (equal? k "__metadata__"))) (hash-keys hdr)))
                         (a-key (let lp ((xs ks))
                                  (cond ((null? xs) #f)
                                        ((%ends-with? (car xs) "lora_A.weight") (car xs))
                                        (else (lp (cdr xs))))))
                         (b-key (let lp ((xs ks))
                                  (cond ((null? xs) #f)
                                        ((%ends-with? (car xs) "lora_B.weight") (car xs))
                                        (else (lp (cdr xs)))))))
                    (if (not (and a-key b-key))
                      (values #f 'missing-lora-tensors)
                      (let* ((ae   (hash-get hdr a-key))
                             (be   (hash-get hdr b-key))
                             (adt  (and (hash-table? ae) (hash-get ae "dtype")))
                             (bdt  (and (hash-table? be) (hash-get be "dtype")))
                             (ashp (and (hash-table? ae) (hash-get ae "shape")))
                             (bshp (and (hash-table? be) (hash-get be "shape")))
                             (aoff (and (hash-table? ae) (hash-get ae "data_offsets")))
                             (boff (and (hash-table? be) (hash-get be "data_offsets")))
                             (plen (- flen (+ 8 hlen))))
                        (if (not (and (or (equal? adt "F32") (equal? adt "F16"))
                                      (or (equal? bdt "F32") (equal? bdt "F16"))
                                      (list? ashp) (= (length ashp) 2)
                                      (list? bshp) (= (length bshp) 2)
                                      (list? aoff) (= (length aoff) 2)
                                      (list? boff) (= (length boff) 2)))
                          (values #f 'invalid-tensor-descriptor)
                          (let* ((rank  (car ashp))
                                 (d-in  (cadr ashp))
                                 (d-out (car bshp))
                                 (rb    (cadr bshp))
                                 (a0 (car aoff)) (a1 (cadr aoff))
                                 (b0 (car boff)) (b1 (cadr boff))
                                 (aesz (if (equal? adt "F16") 2 4))
                                 (besz (if (equal? bdt "F16") 2 4)))
                            (if (not (and (> rank 0) (> d-in 0) (> d-out 0) (= rank rb)
                                          (<= 0 a0) (<= a0 a1) (<= a1 plen)
                                          (<= 0 b0) (<= b0 b1) (<= b1 plen)
                                          (= (- a1 a0) (* rank d-in aesz))
                                          (= (- b1 b0) (* d-out rank besz))))
                              (values #f 'shape-or-offset-mismatch)
                              (let* ((af (%decode-tensor-f32 buf (+ 8 hlen a0) (* rank d-in) adt))
                                     (bf (%decode-tensor-f32 buf (+ 8 hlen b0) (* d-out rank) bdt))
                                     (m-alp (and (hash-table? meta) (hash-get meta "alpha")
                                                 (string->number (hash-get meta "alpha"))))
                                     (alp   (exact->inexact (or alpha-ovr m-alp (exact->inexact rank))))
                                     (sc    (exact->inexact (or scale-ovr (/ alp (exact->inexact rank))))))
                                (cond
                                 ((or (not (%st-f32vec-all-finite? af))
                                      (not (%st-f32vec-all-finite? bf)))
                                  (values #f 'non-finite-weight))
                                 ((not (and (flfinite? alp) (flfinite? sc)))
                                  (values #f 'non-finite-scale))
                                 (else
                                  (let* ((m-rol (and (hash-table? meta) (hash-get meta "role")
                                                     (string->symbol (hash-get meta "role"))))
                                         (rol   (or role-override (and (symbol? m-rol) (delta-role-valid? m-rol) m-rol)
                                                    'task-skill))
                                         (m-lyr (and (hash-table? meta) (hash-get meta "layer")
                                                     (string->number (hash-get meta "layer"))))
                                         (m-mod (and (hash-table? meta) (hash-get meta "target_module")))
                                         ;; Anti-spoof: ALWAYS take max(measured_frobenius, max(0, claimed_meta_norm))!
                                         (meas-nbps (compute-delta-frobenius-norm-bps af bf sc))
                                         (meta-nbps (or (and (hash-table? meta) (hash-get meta "norm_bps")
                                                             (string->number (hash-get meta "norm_bps")))
                                                        0))
                                         (eff-nbps (max meas-nbps (max 0 (inexact->exact (floor meta-nbps))))))
                                    (values #t
                                            (make-delta-stratum
                                              did rol rank d-in d-out
                                              scale-bps: (inexact->exact (flround (fl* (flabs sc) 10000.0)))
                                              scale-f32: sc
                                              alpha: alp
                                              norm-bps: eff-nbps
                                              domain-tag: domain-tag
                                              layer: (if (integer? m-lyr) m-lyr 0)
                                              target-module: (if (string? m-mod) (string->symbol m-mod) 'any)
                                              dtype: (if (equal? adt "F16") 'f16 'f32)
                                              storage-bytes: flen
                                              a-f32: af
                                              b-f32: bf
                                              parents: pars))))))))))))))))))))))

(def (hot-load-lora-safetensors! reg (path : :string) (did : :symbol) (domain-tag : :integer)
                                 role: (role-override #f)
                                 alpha-override: (alpha-ovr #f)
                                 scale-override: (scale-ovr #f)
                                 parents: (pars '()))
  (let-values (((ok? res) (load-lora-safetensors
                            path did domain-tag
                            role: role-override alpha-override: alpha-ovr
                            scale-override: scale-ovr parents: pars)))
    (if (not ok?)
      (values #f #f res)
      (let-values (((adm? bank-or-rsn) (.call reg .hot-load! res)))
        (if adm?
          (values #t res bank-or-rsn)
          (values #f #f bank-or-rsn))))))

;; In-place FP32 low-rank residual update for row `row-idx`:
;;   out[row-idx, 0..d_out) += scale_f32 * B * (A * x[row-idx, 0..d_in))
;; Strictly no-op (`0-ULP` bit-exact invariance) when `scale_f32 == 0.0`!
(def (apply-delta-stratum-row-f32! delta (x-f32 : :f32vector) (out-f32 : :f32vector) (row-idx : :fixnum))
  (let ((sc (.@ delta scale-f32))
        (af (.@ delta a-f32))
        (bf (.@ delta b-f32)))
    (when (and af bf (not (fl= sc 0.0)))
      (let* ((r    (:- (.@ delta rank) :fixnum))
             (din  (:- (.@ delta d-in) :fixnum))
             (dout (:- (.@ delta d-out) :fixnum))
             (xoff (fx* row-idx din))
             (ooff (fx* row-idx dout)))
        (unless (and (fx>= row-idx 0) (fx> r 0) (fx> din 0) (fx> dout 0)
                     (fx<= (fx+ xoff din) (f32vector-length x-f32))
                     (fx<= (fx+ ooff dout) (f32vector-length out-f32)))
          (error "apply-delta-stratum-row-f32!: row or vector bounds exceeded"
                 row-idx din dout (f32vector-length x-f32) (f32vector-length out-f32)))
        (let ((tmp (make-f32vector r 0.0)))
        ;; Stage 1: tmp[k] = dot(A[k, 0..din), x[row, 0..din)) (single pass over x!)
        (let lp-k ((k 0))
          (when (fx< k r)
            (let ((aoff (fx* k din)))
              (let lp-j ((j 0) (acc 0.0))
                (if (fx>= j din)
                  (f32vector-set! tmp k acc)
                  (lp-j (fx+ j 1)
                        (fl+ acc (fl* (f32vector-ref af (fx+ aoff j))
                                      (f32vector-ref x-f32 (fx+ xoff j))))))))
            (lp-k (fx+ k 1))))
        ;; Stage 2: out[row, i] += scale * dot(B[i, 0..r), tmp[0..r))
        (let lp-i ((i 0))
          (when (fx< i dout)
            (let ((boff (fx* i r)))
              (let lp-k ((k 0) (acc 0.0))
                (if (fx>= k r)
                  (f32vector-set! out-f32 (fx+ ooff i)
                                  (fl+ (f32vector-ref out-f32 (fx+ ooff i)) (fl* sc acc)))
                  (lp-k (fx+ k 1)
                        (fl+ acc (fl* (f32vector-ref bf (fx+ boff k))
                                      (f32vector-ref tmp k)))))))
            (lp-i (fx+ i 1)))))))))

(def (apply-composed-deltas-row-f32! (strata : :list) (x-f32 : :f32vector)
                                     (out-f32 : :f32vector) (row-idx : :fixnum))
  (for-each
    (lambda (d) (apply-delta-stratum-row-f32! d x-f32 out-f32 row-idx))
    (dedupe-c4-delta-strata strata)))

(def (apply-composed-deltas-batch-f32! (strata : :list) (x-f32 : :f32vector)
                                       (out-f32 : :f32vector) (batch : :fixnum))
  (let ((ded (dedupe-c4-delta-strata strata)))
    (let lp ((b 0))
      (when (fx< b batch)
        (for-each (lambda (d) (apply-delta-stratum-row-f32! d x-f32 out-f32 b)) ded)
        (lp (fx+ b 1))))))
