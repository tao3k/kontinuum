;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Gerbil-Scheme Whole-Adapter Multi-Layer HuggingFace PEFT Package Loader
;;; (`F32` / `F16` / `BF16` + `adapter_config.json`), Candidate-Indexed Sparse
;;; Vocab-Head LoRA Executor & FNV-64 Sealed Hibernation Manifest
;;; (`runtime/residency/peft-adapter-bundle.ss`, ADR-0093 x ADR-0099).
;;;
;;; Strict Zero-C & Plane-2 Guarantees:
;;;   - ZERO new C / Metal / CUDA lines; ZERO `server/` imports.
;;;   - Parses & writes standard multi-layer PEFT packages (`adapter_config.json`
;;;     with `r`, `lora_alpha`, `target_modules`, `alpha_pattern`, `rank_pattern`,
;;;     plus `adapter_model.safetensors` with arbitrary `N` `(lora_A, lora_B)` pairs
;;;     in `F32`, `F16`, or IEEE-754 `BF16`).
;;;   - All-or-nothing transactional hot-load into `DeltaStratumRegistryProto.`:
;;;     if ANY single layer fails shape, dtype, per-layer cap, or anti-spoof
;;;     Frobenius norm validation, ZERO partial deltas leak into the active bank.
;;;   - Candidate-indexed sparse `lm_head` LoRA (`apply-sparse-vocab-delta-row-f32!`)
;;;     evaluates `B[cand_ids[i], :] . (A * x)` strictly on active candidate rows
;;;     (ZERO `[B, V]` allocation; exact equivalence to full-vocab LoRA sliced at C).
;;;   - Tamper-evident FNV-64 sealed hibernation manifest (`:std/encoding/json`).

(import :std/encoding/json
        :clan/poo/object
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-u8vector)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-ref-u64-le u8-put-u64-le!)
        :tao3k/kontinuum/runtime/residency/quantized-delta-strata
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/peft-adapter-manifest
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-create-directory* host-storage-file-exists? host-storage-path-expand host-storage-read-file-u8vector)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-write-subu8vector!))

(export bf16-bits->flonum
        flonum->bf16-bits
        fnv64-u8vector
        fnv64-string
        parse-peft-lora-key
        PeftAdapterBundleProto.
        make-peft-adapter-bundle
        write-peft-adapter-package!
        load-peft-adapter-package
        hot-load-peft-adapter-package!
        apply-sparse-vocab-delta-row-f32!
        apply-composed-sparse-vocab-deltas-row-f32!
        apply-composed-sparse-vocab-deltas-batch-f32!
        seal-peft-bundle-manifest
        verify-peft-bundle-manifest
        save-sealed-peft-manifest!
        load-and-verify-sealed-peft-manifest
        peft-adapter-bundle-tmp-cleanup-fault-count
        reset-peft-adapter-bundle-tmp-cleanup-fault-count!
        peft-adapter-bundle-fault-count
        reset-peft-adapter-bundle-fault-count!)

(def +max-peft-header-bytes+ (* 32 1024 1024))

;; Exact IEEE-754 bfloat16 (`BF16`) decode: upper 16 bits of binary32 (exact).
(def (bf16-bits->flonum (b16 : :fixnum)) => :flonum
  (f32-bits->flonum (arithmetic-shift (bitwise-and b16 #xFFFF) 16)))

;; IEEE-754 bfloat16 (`BF16`) encode with round-to-nearest-even (RNE).
(def (flonum->bf16-bits (v : :flonum)) => :fixnum
  (let* ((w (flonum->f32-bits v))
         (exp (bitwise-and (arithmetic-shift w -23) #xFF)))
    (if (= exp #xFF)
      ;; Preserve Inf and quiet NaN in upper 16 bits
      (let ((frac (bitwise-and w #x7FFFFF)))
        (if (= frac 0)
          (bitwise-and (arithmetic-shift w -16) #xFFFF)
          (bitwise-ior (bitwise-and (arithmetic-shift w -16) #xFFFF) #x0040)))
      (let* ((lsb   (bitwise-and (arithmetic-shift w -16) 1))
             (rbias (+ #x7FFF lsb))
             (rnd   (+ w rbias)))
        (bitwise-and (arithmetic-shift rnd -16) #xFFFF)))))

(def (%read-u64-le (u8 : :u8vector) (off : :fixnum)) => :integer
  (:- (u8-ref-u64-le u8 off) :integer))

(def (%write-u64-le! (u8 : :u8vector) (off : :fixnum) (val : :integer))
  (u8-put-u64-le! u8 off val))

(def (%split-dots (s : :string)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0) (start 0) (acc '()))
      (cond
       ((fx>= i n) (reverse (cons (substring s start n) acc)))
       ((char=? (string-ref s i) #\.)
        (lp (fx+ i 1) (fx+ i 1) (cons (substring s start i) acc)))
       (else (lp (fx+ i 1) start acc))))))

(def (%ends-with? (s : :string) (sfx : :string)) => :boolean
  (let ((sl (string-length s)) (xl (string-length sfx)))
    (and (>= sl xl) (equal? (substring s (- sl xl) sl) sfx))))

;; Parse HuggingFace PEFT or GGUF-style LoRA tensor name into:
;;   `(values prefix kind layer target-module-symbol)` or `(values #f #f -1 'unknown)`.
;; Recognizes:
;;   - `base_model.model.model.layers.<L>.<group>.<mod>.lora_{A,B}.weight`
;;   - `model.layers.<L>.<group>.<mod>.lora_{A,B}.weight`
;;   - `blk.<L>.<mod>.lora_{A,B}.weight`
;;   - `[base_model.model.]lm_head.lora_{A,B}.weight` (layer = -1, target = 'lm_head)
(def (parse-peft-lora-key (key : :string))
  (let ((kind (cond ((%ends-with? key ".lora_A.weight") 'A)
                    ((%ends-with? key ".lora_B.weight") 'B)
                    (else #f))))
    (if (not kind)
      (values #f #f -1 'unknown)
      (let* ((slen   (string-length ".lora_A.weight"))
             (prefix (substring key 0 (- (string-length key) slen)))
             (parts  (%split-dots prefix))
             (tmod-s (if (pair? parts) (car (reverse parts)) "any"))
             (lyr    (let lp ((xs parts))
                       (cond
                        ((or (null? xs) (null? (cdr xs))) -1)
                        ((or (equal? (car xs) "layers") (equal? (car xs) "blk"))
                         (let ((v (string->number (cadr xs))))
                           (if (and (integer? v) (>= v 0)) v -1)))
                        (else (lp (cdr xs)))))))
        (values prefix kind lyr (string->symbol tmod-s))))))

(def (%dtype-elem-bytes (dt : :string))
  (cond ((equal? dt "F32") 4)
        ((or (equal? dt "F16") (equal? dt "BF16")) 2)
        (else #f)))

(def (%dtype-symbol (dt : :string)) => :symbol
  (cond ((equal? dt "F16")  'f16)
        ((equal? dt "BF16") 'bf16)
        (else 'f32)))

(def (%decode-tensor-any-f32 (buf : :u8vector) (start : :integer)
                             (count : :fixnum) (dtype : :string))
  (let ((out (make-f32vector count 0.0)))
    (cond
     ((equal? dtype "F32")
      (let lp ((i 0))
        (when (fx< i count)
          (let* ((p (+ start (* i 4)))
                 (w (bitwise-ior (u8vector-ref buf p)
                                 (arithmetic-shift (u8vector-ref buf (+ p 1)) 8)
                                 (arithmetic-shift (u8vector-ref buf (+ p 2)) 16)
                                 (arithmetic-shift (u8vector-ref buf (+ p 3)) 24))))
            (f32vector-set! out i (f32-bits->flonum w))
            (lp (fx+ i 1)))))
      out)
     ((equal? dtype "F16")
      (let lp ((i 0))
        (when (fx< i count)
          (let* ((p (+ start (* i 2)))
                 (h (fxior (u8vector-ref buf p)
                           (fxarithmetic-shift-left (u8vector-ref buf (+ p 1)) 8))))
            (f32vector-set! out i (f16-bits->flonum h))
            (lp (fx+ i 1)))))
      out)
     ((equal? dtype "BF16")
      (let lp ((i 0))
        (when (fx< i count)
          (let* ((p (+ start (* i 2)))
                 (h (fxior (u8vector-ref buf p)
                           (fxarithmetic-shift-left (u8vector-ref buf (+ p 1)) 8))))
            (f32vector-set! out i (bf16-bits->flonum h))
            (lp (fx+ i 1)))))
      out)
     (else #f))))

(def (%encode-tensor-any! (dst : :u8vector) (off : :integer)
                          (src : :f32vector) (count : :fixnum) (dtype : :string))
  (let lp ((i 0))
    (when (fx< i count)
      (let ((v (f32vector-ref src i)))
        (cond
         ((equal? dtype "F16")
          (let ((h (flonum->f16-bits v)) (p (+ off (* i 2))))
            (u8vector-set! dst p (fxand h #xFF))
            (u8vector-set! dst (+ p 1) (fxarithmetic-shift-right h 8))))
         ((equal? dtype "BF16")
          (let ((h (flonum->bf16-bits v)) (p (+ off (* i 2))))
            (u8vector-set! dst p (fxand h #xFF))
            (u8vector-set! dst (+ p 1) (fxarithmetic-shift-right h 8))))
         (else
          (let ((w (flonum->f32-bits v)) (p (+ off (* i 4))))
            (u8vector-set! dst p (bitwise-and w #xFF))
            (u8vector-set! dst (+ p 1) (bitwise-and (arithmetic-shift w -8) #xFF))
            (u8vector-set! dst (+ p 2) (bitwise-and (arithmetic-shift w -16) #xFF))
            (u8vector-set! dst (+ p 3) (bitwise-and (arithmetic-shift w -24) #xFF))))))
      (lp (fx+ i 1)))))

(def (%json->bytes obj) => :u8vector
  (let ((sp (open-output-string)))
    (write-json sp obj)
    (string->bytes (get-output-string sp))))

;; Open prototype for an O(1) `(layer, target-module)`-indexed PEFT adapter bundle.
(def PeftAdapterBundleProto.
  (.o (:: @ [])
      bundle-id: 'unnamed-bundle
      domain-tag: 1
      peft-type: 'LORA
      default-rank: 8
      default-alpha: 8.0
      total-norm-bps: 0
      total-bytes: 0
      active-bank: 0))
(force-object PeftAdapterBundleProto.)

(def (make-peft-adapter-bundle (bid : :symbol) (dtag : :integer) (deltas : :list)
                               default-rank: (drank 8)
                               default-alpha: (dalpha 8.0)
                               total-bytes: (tbytes 0)
                               active-bank: (abank 0))
  (let ((idx-ht (make-hash-table))
        (layer-norm-ht (make-hash-table))
        (tnorm 0))
    (for-each
      (lambda (d)
        (let* ((l (.@ d layer))
               (m (.@ d target-module))
               (k (cons l m))
               (nb (.@ d norm-bps)))
          (hash-put! idx-ht k (append (or (hash-get idx-ht k) '()) (list d)))
          (hash-put! layer-norm-ht l (+ (or (hash-get layer-norm-ht l) 0) nb))
          (set! tnorm (+ tnorm nb))))
      deltas)
    (let ((o (.o (:: @ [PeftAdapterBundleProto.])
        bundle-id: bid
        domain-tag: dtag
        default-rank: drank
        default-alpha: (exact->inexact dalpha)
        total-norm-bps: tnorm
        total-bytes: tbytes
        active-bank: abank
        .all-deltas: (lambda () deltas)
        .delta-count: (lambda () (length deltas))
        .lookup: (lambda ((lyr : :integer) (tmod : :symbol))
                   (or (hash-get idx-ht (cons lyr tmod)) '()))
        .delta-ids-for: (lambda ((lyr : :integer) (tmod : :symbol))
                          (map (lambda (d) (.@ d id))
                               (or (hash-get idx-ht (cons lyr tmod)) '())))
        .layer-norm-bps: (lambda ((lyr : :integer))
                           (or (hash-get layer-norm-ht lyr) 0))
        .layer-norms-hash: (lambda () layer-norm-ht)
        .summary:
          (lambda ()
            (hash ("bundle_id"      (symbol->string bid))
                  ("domain_tag"     dtag)
                  ("delta_count"    (length deltas))
                  ("total_norm_bps" tnorm)
                  ("total_bytes"    tbytes)
                  ("active_bank"    abank))))))
      (force-object o) o)))

;; Write a real multi-layer HuggingFace PEFT directory containing:
;;   - `adapter_config.json` (`peft_type`, `r`, `lora_alpha`, `target_modules`,
;;     `alpha_pattern`, `rank_pattern`)
;;   - `adapter_model.safetensors` (`F32` / `F16` / `BF16` mixed per tensor pair!)
;; Each element in `entries` is a hash with keys:
;;   `"prefix"`, `"dtype"`, `"rank"`, `"d_in"`, `"d_out"`, `"a_f32"`, `"b_f32"`,
;;   and optional `"role"`, `"meta_norm_bps"`.
(def (write-peft-adapter-package! (dir : :string) (entries : :list)
                                  default-rank: (drank 8)
                                  default-alpha: (dalpha 8.0)
                                  alpha-pattern: (apat #f)
                                  rank-pattern: (rpat #f)
                                  target-modules: (tmods '("q_proj" "o_proj" "gate_proj" "lm_head")))
  (host-storage-create-directory* dir)
  (let* ((cfg-path (host-storage-path-expand "adapter_config.json" dir))
         (st-path  (host-storage-path-expand "adapter_model.safetensors" dir))
         (cfg      (let ((h (make-hash-table)))
                     (hash-put! h "peft_type" "LORA")
                     (hash-put! h "r" drank)
                     (hash-put! h "lora_alpha" dalpha)
                     (hash-put! h "target_modules" tmods)
                     (when (hash-table? apat) (hash-put! h "alpha_pattern" apat))
                     (when (hash-table? rpat) (hash-put! h "rank_pattern" rpat))
                     h))
         (meta     (make-hash-table))
         (hdr      (make-hash-table))
         (payload-off 0)
         (plan     '()))
    (hash-put! meta "format" "pt")
    (for-each
      (lambda (e)
        (let* ((pfx  (hash-get e "prefix"))
               (dt   (or (hash-get e "dtype") "F32"))
               (esz  (or (%dtype-elem-bytes dt) (error "unsupported dtype" dt)))
               (r    (hash-get e "rank"))
               (din  (hash-get e "d_in"))
               (dout (hash-get e "d_out"))
               (af   (hash-get e "a_f32"))
               (bf   (hash-get e "b_f32"))
               (rol  (hash-get e "role"))
               (mnb  (hash-get e "meta_norm_bps"))
               (acnt (* r din))
               (bcnt (* dout r))
               (alen (* acnt esz))
               (blen (* bcnt esz))
               (a0   payload-off)
               (a1   (+ a0 alen))
               (b0   a1)
               (b1   (+ b0 blen)))
          (hash-put! hdr (string-append pfx ".lora_A.weight")
                     (hash ("dtype" dt) ("shape" (list r din)) ("data_offsets" (list a0 a1))))
          (hash-put! hdr (string-append pfx ".lora_B.weight")
                     (hash ("dtype" dt) ("shape" (list dout r)) ("data_offsets" (list b0 b1))))
          (when rol
            (hash-put! meta (string-append "role:" pfx)
                       (if (symbol? rol) (symbol->string rol) rol)))
          (when (integer? mnb)
            (hash-put! meta (string-append "norm_bps:" pfx) (number->string mnb)))
          (set! plan (cons (list af acnt a0 dt bf bcnt b0) plan))
          (set! payload-off b1)))
      entries)
    (hash-put! hdr "__metadata__" meta)
    (let* ((hbytes (%json->bytes hdr))
           (hlen   (u8vector-length hbytes))
           (out    (make-u8vector (+ 8 hlen payload-off) 0))
           (pbase  (+ 8 hlen)))
      (%write-u64-le! out 0 hlen)
      (subu8vector-move! hbytes 0 hlen out 8)
      (for-each
        (lambda (it)
          (let ((af (list-ref it 0)) (acnt (list-ref it 1)) (a0 (list-ref it 2))
                (dt (list-ref it 3)) (bf (list-ref it 4)) (bcnt (list-ref it 5))
                (b0 (list-ref it 6)))
            (%encode-tensor-any! out (+ pbase a0) af acnt dt)
            (%encode-tensor-any! out (+ pbase b0) bf bcnt dt)))
        (reverse plan))
      (%peft-write-atomic! cfg-path (lambda (p) (write-json p cfg)))
      (%peft-write-atomic! st-path (lambda (p) (host-port-write-subu8vector! out 0 (u8vector-length out) p)))
      (values cfg-path st-path (u8vector-length out)))))

(def (%peft-f32vec-all-finite? (v : :f32vector)) => :boolean
  (let ((n (f32vector-length v)))
    (let lp ((i 0))
      (cond ((fx>= i n) #t)
            ((flfinite? (f32vector-ref v i)) (lp (fx+ i 1)))
            (else #f)))))

(def (%resolve-pattern-number pat (prefix : :string) (tmod-s : :string) default-val)
  (if (not (hash-table? pat))
    default-val
    (or (hash-get pat prefix)
        (hash-get pat tmod-s)
        default-val)))

;; Fail-closed loader for a multi-layer HuggingFace PEFT adapter package directory.
;; Returns `(values #t bundle)` or `(values #f error-symbol)`.
(def (load-peft-adapter-package (dir : :string) (bid : :symbol) (domain-tag : :integer)
                                role-default: (role-def 'task-skill)
                                per-layer-norm-cap-bps: (layer-cap #f))
  (with-catch
    %peft-adapter-bundle-record-fault-mv-io-err!
    (lambda ()
      (let* ((cfg-path (host-storage-path-expand "adapter_config.json" dir))
             (st-path  (host-storage-path-expand "adapter_model.safetensors" dir))
             (cfg (if (host-storage-file-exists? cfg-path)
                    (host-storage-call-with-input-file cfg-path
                      (lambda (p) (read-json p %peft-json-read-opts)))
                    (make-hash-table)))
             (buf  (host-storage-read-file-u8vector st-path))
             (flen (u8vector-length buf)))
        (cond
         ((not (and (integer? domain-tag) (> domain-tag 0))) (values #f 'invalid-domain-tag))
         ((not (hash-table? cfg)) (values #f 'invalid-adapter-config))
         ((< flen 8) (values #f 'truncated-header-len))
         (else
          (let ((hlen (%read-u64-le buf 0)))
            (if (or (= hlen 0) (> hlen +max-peft-header-bytes+) (> (+ 8 hlen) flen))
              (values #f 'invalid-header-len)
              (let* ((hstr (bytes->string (subu8vector buf 8 (+ 8 hlen))))
                     (hdr  (read-json (open-input-string hstr) %peft-json-read-opts)))
                (if (not (hash-table? hdr))
                  (values #f 'invalid-json-header)
                  (let* ((meta   (hash-get hdr "__metadata__"))
                         (drank  (or (hash-get cfg "r") 8))
                         (raw-a  (or (hash-get cfg "lora_alpha") drank))
                         (dalpha (and (number? raw-a) (exact->inexact raw-a)))
                         (apat   (hash-get cfg "alpha_pattern"))
                         (rpat   (hash-get cfg "rank_pattern"))
                         (pairs  (make-hash-table))
                         (plen   (- flen (+ 8 hlen))))
                    (if (not (and (integer? drank) (> drank 0)
                                  (flonum? dalpha) (flfinite? dalpha) (fl>= dalpha 0.0)))
                      (values #f 'invalid-adapter-config)
                      (begin
                        (for-each
                          (lambda (k)
                            (unless (equal? k "__metadata__")
                              (let-values (((pfx kind lyr tmod) (parse-peft-lora-key k)))
                                (when pfx
                                  (let ((rec (or (hash-get pairs pfx) (vector #f #f lyr tmod))))
                                    (if (eq? kind 'A)
                                      (vector-set! rec 0 (hash-get hdr k))
                                      (vector-set! rec 1 (hash-get hdr k)))
                                    (hash-put! pairs pfx rec))))))
                          (hash-keys hdr))
                        (let ((pfxs (%sort-by (hash-keys pairs) string<?))
                              (lyr-sums (make-hash-table)))
                          (if (null? pfxs)
                            (values #f 'missing-lora-tensors)
                            (let lp ((xs pfxs) (acc '()))
                              (if (null? xs)
                                (values #t
                                        (make-peft-adapter-bundle
                                          bid domain-tag (reverse acc)
                                          default-rank: drank
                                          default-alpha: dalpha
                                          total-bytes: flen))
                                (let* ((pfx  (car xs))
                                       (rec  (hash-get pairs pfx))
                                       (ae   (vector-ref rec 0))
                                       (be   (vector-ref rec 1))
                                       (lyr  (vector-ref rec 2))
                                       (tmod (vector-ref rec 3))
                                       (tmod-s (symbol->string tmod)))
                                  (if (not (and (hash-table? ae) (hash-table? be)))
                                    (values #f 'unpaired-lora-tensor)
                                    (let* ((adt  (hash-get ae "dtype"))
                                           (bdt  (hash-get be "dtype"))
                                           (aesz (and (string? adt) (%dtype-elem-bytes adt)))
                                           (besz (and (string? bdt) (%dtype-elem-bytes bdt)))
                                           (ashp (hash-get ae "shape"))
                                           (bshp (hash-get be "shape"))
                                           (aoff (hash-get ae "data_offsets"))
                                           (boff (hash-get be "data_offsets")))
                                      (if (not (and aesz besz
                                                    (list? ashp) (= (length ashp) 2)
                                                    (list? bshp) (= (length bshp) 2)
                                                    (list? aoff) (= (length aoff) 2)
                                                    (list? boff) (= (length boff) 2)))
                                        (values #f 'invalid-tensor-descriptor)
                                        (let* ((rank  (car ashp)) (d-in (cadr ashp))
                                               (d-out (car bshp)) (rb   (cadr bshp))
                                               (exp-r (%resolve-pattern-number rpat pfx tmod-s #f))
                                               (a0 (car aoff)) (a1 (cadr aoff))
                                               (b0 (car boff)) (b1 (cadr boff)))
                                          (if (not (and (> rank 0) (> d-in 0) (> d-out 0) (= rank rb)
                                                        (or (not exp-r) (= rank exp-r))
                                                        (<= 0 a0) (<= a0 a1) (<= a1 plen)
                                                        (<= 0 b0) (<= b0 b1) (<= b1 plen)
                                                        (= (- a1 a0) (* rank d-in aesz))
                                                        (= (- b1 b0) (* d-out rank besz))))
                                            (values #f 'shape-or-offset-mismatch)
                                            (let* ((af   (%decode-tensor-any-f32 buf (+ 8 hlen a0) (* rank d-in) adt))
                                                   (bf   (%decode-tensor-any-f32 buf (+ 8 hlen b0) (* d-out rank) bdt))
                                                   (raw-p (%resolve-pattern-number apat pfx tmod-s dalpha))
                                                   (alp  (and (number? raw-p) (exact->inexact raw-p)))
                                                   (sc   (and (flonum? alp) (fl/ alp (exact->inexact rank)))))
                                              (cond
                                               ((or (not (%peft-f32vec-all-finite? af))
                                                    (not (%peft-f32vec-all-finite? bf)))
                                                (values #f 'non-finite-weight))
                                               ((not (and (flonum? alp) (flfinite? alp) (fl>= alp 0.0)
                                                          (flonum? sc) (flfinite? sc)))
                                                (values #f 'invalid-adapter-config))
                                               (else
                                                (let* ((mrol (and (hash-table? meta)
                                                                  (hash-get meta (string-append "role:" pfx))))
                                                       (rsym (and (string? mrol) (string->symbol mrol)))
                                                       (rol  (if (and rsym (delta-role-valid? rsym)) rsym role-def))
                                                       (meas (compute-delta-frobenius-norm-bps af bf sc))
                                                       (mnb-s (and (hash-table? meta)
                                                                   (hash-get meta (string-append "norm_bps:" pfx))))
                                                       (mnb  (or (and (string? mnb-s) (string->number mnb-s)) 0))
                                                       (eff  (max meas (max 0 (inexact->exact (floor mnb)))))
                                                       (lsum (+ (or (hash-get lyr-sums lyr) 0) eff))
                                                       (did  (string->symbol
                                                               (string-append (symbol->string bid) ":" pfx))))
                                                  (if (and layer-cap (> lsum layer-cap))
                                                    (values #f 'layer-norm-cap-exceeded)
                                                    (begin
                                                      (hash-put! lyr-sums lyr lsum)
                                                      (lp (cdr xs)
                                                          (cons (make-delta-stratum
                                                                  did rol rank d-in d-out
                                                                  scale-bps: (inexact->exact (flround (fl* (flabs sc) 10000.0)))
                                                                  scale-f32: sc
                                                                  alpha: alp
                                                                  norm-bps: eff
                                                                  domain-tag: domain-tag
                                                                  layer: lyr
                                                                  target-module: tmod
                                                                  dtype: (%dtype-symbol adt)
                                                                  storage-bytes: (+ (- a1 a0) (- b1 b0))
                                                                  a-f32: af
                                                                  b-f32: bf)
                                                                acc)))))))))))))))))))))))))))))))

;; All-or-nothing transactional hot-load of a whole multi-layer PEFT package into `reg`
;; via single-lock `.hot-load-batch!`: ZERO partial leak on any rejection.
(def (hot-load-peft-adapter-package! reg (dir : :string) (bid : :symbol) (domain-tag : :integer)
                                     role-default: (role-def 'task-skill)
                                     per-layer-norm-cap-bps: (layer-cap #f)
                                     require-compressed?: (req-comp? #t))
  (let-values (((ok? b-or-rsn) (load-peft-adapter-package
                                 dir bid domain-tag
                                 role-default: role-def
                                 per-layer-norm-cap-bps: layer-cap)))
    (if (not ok?)
      (values #f #f b-or-rsn)
      (let ((deltas (.call b-or-rsn .all-deltas)))
        (let-values (((lok? bk-or-rsn) (.call reg .hot-load-batch! deltas req-comp?)))
          (if (not lok?)
            (values #f #f bk-or-rsn)
            (values #t
                    (make-peft-adapter-bundle
                      bid domain-tag deltas
                      default-rank: (.@ b-or-rsn default-rank)
                      default-alpha: (.@ b-or-rsn default-alpha)
                      total-bytes: (.@ b-or-rsn total-bytes)
                      active-bank: bk-or-rsn)
                    bk-or-rsn)))))))
