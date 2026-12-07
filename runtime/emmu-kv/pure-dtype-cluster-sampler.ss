;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0162: Zero-FFI Pure-Scheme Universal 12-DType Traits, Cluster Overclock
;;; Headroom Planners, SplitMix64 Deterministic Sampler PRNG, FNV-64 Span Hash,
;;; UTF-8 BPE Codepoint Decoder, SSM Ring Budget Guard, and Native `:std/crypto/digest`
;;; SHA-256 (`runtime/emmu-kv/pure-dtype-cluster-sampler.ss`).
;;;
;;; Replaces 17 pure-logic/crypto C FFI bindings across `csrc/ffi-engine.ss` (12),
;;; `csrc/ffi-verify.ss` (3), `csrc/ffi-arena.ss` (1), and `csrc/ffi-looped.ss` (1).
;;; ZERO C FFI imports!

(import :std/crypto/digest)

(export dtype-name-pure
        dtype-parse-pure
        dtype-is-quantized-pure
        dtype-supports-0ulp-pure
        dtype-matrix-bytes-pure
        lazy-host-safe-headroom-pure
        lazy-cluster-peer-can-accept-offload-pure
        lazy-cluster-total-safe-headroom-pure
        lazy-cluster-peer-heartbeat-fresh-pure
        lazy-cluster-effective-peer-safe-headroom-pure
        lazy-cluster-select-transport-pure
        sampler-uniform-pure
        sampler-choice-seed-pure
        format-fnv64-span-u8-pure
        bpe-decode-utf8-cp-pure
        ssm-ring-max-rows-checked-pure
        sha256-hash-u8-pure!)

;; ============================================================================
;; 1. Universal 12-DType Traits Table (`csrc/core/dtype_traits.c`)
;; ============================================================================

(def +dtype-names+
  '#("f32" "f16" "q4_0" "bf16" "fp8_e4m3" "fp8_e5m2"
     "q8_0" "q4_k_m" "q6_k" "awq_int4" "mxfp4" "ptq1_0"))

(def +dtype-block-elems+
  '#(1 1 32 1 1 1 32 256 256 128 32 128))

(def +dtype-block-bytes+
  '#(4 2 18 2 1 1 34 144 210 72 17 28))

(def +dtype-is-quantized+
  '#(0 0 1 0 1 1 1 1 1 1 1 1))

(def +dtype-supports-0ulp+
  '#(1 1 1 1 1 1 1 1 1 0 1 1))

(def (dtype-name-pure (dt : :fixnum)) => :string
  (if (and (fx>= dt 0) (fx< dt 12))
    (vector-ref +dtype-names+ dt)
    "unknown"))

(def (dtype-parse-pure (name : :string)) => :fixnum
  (if (fx= (string-length name) 0)
    -1
    (let ((s (string-downcase name)))
      (cond
        ((or (string=? s "f32") (string=? s "fp32") (string=? s "float32")) 0)
        ((or (string=? s "f16") (string=? s "fp16") (string=? s "float16")) 1)
        ((or (string=? s "q4") (string=? s "q4_0")) 2)
        ((or (string=? s "bf16") (string=? s "bfloat16")) 3)
        ((or (string=? s "fp8") (string=? s "fp8_e4m3") (string=? s "e4m3")) 4)
        ((or (string=? s "fp8_e5m2") (string=? s "e5m2")) 5)
        ((or (string=? s "q8") (string=? s "q8_0")) 6)
        ((or (string=? s "q4_k_m") (string=? s "q4_k")) 7)
        ((string=? s "q6_k") 8)
        ((or (string=? s "awq") (string=? s "awq_int4")) 9)
        ((string=? s "mxfp4") 10)
        ((or (string=? s "ptq1_0") (string=? s "ptq1") (string=? s "bonsai")) 11)
        (else -1)))))

(def (dtype-is-quantized-pure (dt : :fixnum)) => :fixnum
  (if (and (fx>= dt 0) (fx< dt 12))
    (vector-ref +dtype-is-quantized+ dt)
    0))

(def (dtype-supports-0ulp-pure (dt : :fixnum)) => :fixnum
  (if (and (fx>= dt 0) (fx< dt 12))
    (vector-ref +dtype-supports-0ulp+ dt)
    0))

(def (dtype-matrix-bytes-pure (dt : :fixnum) rows cols)
  (let ((res
         (cond
           ((or (fx< dt 0) (fx>= dt 12) (<= rows 0) (<= cols 0)) 0)
           ((fx= dt 2)
            ;; Q4_0 split-SoA layout: align16(rows * (cols / 2)) + rows * (cols / 32) * 2
            (if (not (= (bitwise-and cols 31) 0))
              0
              (let* ((raw (* rows (quotient cols 2)))
                     (qs  (bitwise-and (+ raw 15) (bitwise-not 15)))
                     (nb  (quotient cols 32)))
                (+ qs (* rows nb 2)))))
           (else
            (let ((be (vector-ref +dtype-block-elems+ dt))
                  (bb (vector-ref +dtype-block-bytes+ dt)))
              (if (not (= (modulo cols be) 0))
                0
                (* rows (quotient cols be) bb)))))))
    (if (> res +u64-max+) 0 res)))

;; ============================================================================
;; 2. Cluster Overclock Headroom, Heartbeat & Carrier Planners (Phases 20-24)
;; ============================================================================

(def +u64-max+  #xFFFFFFFFFFFFFFFF)
(def +u64-mask+ #xFFFFFFFFFFFFFFFF)

(def (lazy-host-safe-headroom-pure usable floor host-avail host-reserve vm-pressure)
  (if (>= vm-pressure 2)
    0
    (let* ((model-free (if (> usable floor) (- usable floor) 0))
           (host-free  (if (> host-avail host-reserve) (- host-avail host-reserve) 0))
           (raw        (min model-free host-free)))
      (if (= vm-pressure 1) (quotient raw 2) raw))))

(def (lazy-cluster-peer-can-accept-offload-pure peer-safe-headroom peer-vm-pressure expert-bytes) => :fixnum
  (if (and (= peer-vm-pressure 0)
           (> expert-bytes 0)
           (>= peer-safe-headroom expert-bytes))
    1
    0))

(def (lazy-cluster-total-safe-headroom-pure local-safe peer-safe)
  (if (> local-safe (- +u64-max+ peer-safe))
    +u64-max+
    (+ local-safe peer-safe)))

(def (lazy-cluster-peer-heartbeat-fresh-pure now-epoch peer-epoch max-stale-epochs) => :fixnum
  (if (and (<= peer-epoch now-epoch)
           (<= (- now-epoch peer-epoch) max-stale-epochs))
    1
    0))

(def (lazy-cluster-effective-peer-safe-headroom-pure peer-safe-headroom peer-vm-pressure
                                                     now-epoch peer-epoch max-stale-epochs)
  (if (and (= peer-vm-pressure 0)
           (fx= (lazy-cluster-peer-heartbeat-fresh-pure now-epoch peer-epoch max-stale-epochs) 1))
    peer-safe-headroom
    0))

(def (lazy-cluster-select-transport-pure same-host-shm-ok shm-cost-ns
                                         cross-host-roi-ok net-cost-ns nvme-cost-ns) => :fixnum
  (cond
    ((and (not (= same-host-shm-ok 0)) (< shm-cost-ns nvme-cost-ns)) 1)
    ((and (not (= cross-host-roi-ok 0)) (< net-cost-ns nvme-cost-ns)) 2)
    (else 0)))

;; ============================================================================
;; 3. SplitMix64 Deterministic Sampler PRNG (Bit-Identical to `sampler.c`)
;; ============================================================================

(def (splitmix64-mix z0)
  (let* ((z1 (bitwise-and (+ z0 #x9e3779b97f4a7c15) +u64-mask+))
         (z2 (bitwise-and (* (bitwise-xor z1 (arithmetic-shift z1 -30)) #xbf58476d1ce4e5b9) +u64-mask+))
         (z3 (bitwise-and (* (bitwise-xor z2 (arithmetic-shift z2 -27)) #x94d049bb133111eb) +u64-mask+)))
    (bitwise-xor z3 (arithmetic-shift z3 -31))))

(def (sampler-uniform-pure seed step) => :flonum
  (let* ((s64 (bitwise-and seed +u64-mask+))
         (p64 (bitwise-and (* (bitwise-and step #xFFFFFFFF) #x9e3779b97f4a7c15) +u64-mask+))
         (z   (splitmix64-mix (bitwise-xor s64 p64 #x517cc1b727220a95))))
    (fl* (exact->inexact (arithmetic-shift z -11))
         (fl/ 1.0 9007199254740992.0))))

(def (sampler-choice-seed-pure base-seed choice-index)
  (let ((b64 (bitwise-and base-seed +u64-mask+))
        (idx (bitwise-and choice-index #xFFFFFFFF)))
    (if (= idx 0)
      b64
      (let* ((salt0 (splitmix64-mix (bitwise-and (* idx #x9e3779b97f4a7c15) +u64-mask+)))
             (salt  (if (= salt0 0) 1 salt0)))
        (bitwise-xor b64 salt)))))

;; ============================================================================
;; 4. FNV-64 Span Hash, UTF-8 BPE Codepoint, SSM Ring Guard & Native SHA-256
;; ============================================================================

(def (format-fnv64-span-u8-pure (buf : :u8vector) off len)
  (let ((blen (u8vector-length buf)))
    (if (or (< off 0) (< len 0) (> off blen) (> len (- blen off)))
      0
      (let ((end (+ off len)))
        (let lp ((i off :- :fixnum) (h 14695981039346656037))
          (if (fx>= i end)
            (if (= h 0) 1 h)
            (lp (fx+ i 1)
                (bitwise-and (* (bitwise-xor h (u8vector-ref buf i)) 1099511628211)
                             +u64-mask+))))))))

(def (bpe-decode-utf8-cp-pure (buf : :u8vector) (len : :fixnum)) => :fixnum
  (let ((eff (min len (u8vector-length buf))))
    (if (fx<= eff 0)
      0
      (let ((c0 (u8vector-ref buf 0)))
        (cond
          ((fx< c0 #x80)
           (fxior (fxarithmetic-shift-left c0 3) 1))
          ((and (fx= (fxand c0 #xE0) #xC0) (fx>= eff 2)
                (fx= (fxand (u8vector-ref buf 1) #xC0) #x80))
           (let ((cp (fxior (fxarithmetic-shift-left (fxand c0 #x1F) 6)
                            (fxand (u8vector-ref buf 1) #x3F))))
             (fxior (fxarithmetic-shift-left cp 3) 2)))
          ((and (fx= (fxand c0 #xF0) #xE0) (fx>= eff 3)
                (fx= (fxand (u8vector-ref buf 1) #xC0) #x80)
                (fx= (fxand (u8vector-ref buf 2) #xC0) #x80))
           (let ((cp (fxior (fxarithmetic-shift-left (fxand c0 #x0F) 12)
                            (fxarithmetic-shift-left (fxand (u8vector-ref buf 1) #x3F) 6)
                            (fxand (u8vector-ref buf 2) #x3F))))
             (fxior (fxarithmetic-shift-left cp 3) 3)))
          ((and (fx= (fxand c0 #xF8) #xF0) (fx>= eff 4)
                (fx= (fxand (u8vector-ref buf 1) #xC0) #x80)
                (fx= (fxand (u8vector-ref buf 2) #xC0) #x80)
                (fx= (fxand (u8vector-ref buf 3) #xC0) #x80))
           (let ((cp (fxior (fxarithmetic-shift-left (fxand c0 #x07) 18)
                            (fxarithmetic-shift-left (fxand (u8vector-ref buf 1) #x3F) 12)
                            (fxarithmetic-shift-left (fxand (u8vector-ref buf 2) #x3F) 6)
                            (fxand (u8vector-ref buf 3) #x3F))))
             (fxior (fxarithmetic-shift-left cp 3) 4)))
          (else
           (fxior (fxarithmetic-shift-left c0 3) 1)))))))

(def (ssm-ring-max-rows-checked-pure ring-budget-mib ssm-slot-bytes)
  (if (or (<= ring-budget-mib 0) (<= ssm-slot-bytes 0))
    0
    (let ((rows (quotient (* ring-budget-mib 1048576) ssm-slot-bytes)))
      (if (> rows #xFFFFFFFF) #xFFFFFFFF rows))))

(def (sha256-hash-u8-pure! (in-u8 : :u8vector) (len : :fixnum) (out32 : :u8vector)) => :fixnum
  (if (or (fx< len 0) (fx> len (u8vector-length in-u8)) (fx< (u8vector-length out32) 32))
    0
    (let* ((slice (if (fx= len (u8vector-length in-u8)) in-u8 (subu8vector in-u8 0 len)))
           (d     (sha256 slice)))
      (subu8vector-move! d 0 32 out32 0)
      1)))
