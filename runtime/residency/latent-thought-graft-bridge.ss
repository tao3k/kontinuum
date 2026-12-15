;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Co-Resident Multi-Model Latent-Thought Low-Rank Grafting Bridge
;;; & Zero-JSON Double-Sealed Binary IEEE-754 Capsule Codec (`KLTC` v1)
;;; (`runtime/residency/latent-thought-graft-bridge.ss`, ADR-0122 / REQ-TRAP-2..4).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines; ZERO `server/` imports
;;; (`RUNTIME_IMPORTS_SERVER=0`); `:std/encoding/json` NOT used for tensor payloads.
;;;
;;; Provides:
;;;   1. Immutable FNV-64 weight-sealed rank-`r` cross-model latent adapter:
;;;        `P(h_src) = U_dst * diag(s) * (V_src^T * norm(h_src))`
;;;        `h_graft  = h_base + alpha * gate(P(h_src), max_norm)`
;;;      with >20x parameter reduction on `Qwen4 (2048) -> Gemma-4 (3840)` (`r=64`).
;;;   2. Compact binary IEEE-754 capsule (`KLTC` v1, `64 + 4 * K * dim` bytes):
;;;      56-byte header (`magic`, `version=1`, `n_tokens`, `dim`, `domain_tag_u64`,
;;;      `src_model_fnv64`, `dst_model_fnv64`, `policy_seal_fnv64`, inner
;;;      `payload_fnv64`) + little-endian binary32 payload + 8-byte `outer_fnv64`.
;;;      Zero UTF-8 JSON bytes, zero reprefill tokens, exact `0-ULP` round-trip.
;;;   3. Atomic cross-PID binary file persistence (`save-latent-capsule-bin!` /
;;;      `load-latent-capsule-bin!`, `path-expand` only).
;;;   4. Exact 64-bit `(domain_tag, policy_seal, src_model, dst_model)` sealing
;;;      catching `uint32_t` modular collisions (`42` vs `2^32 + 42`) with `403`.
;;;   5. Two-stage atomic projection (`project-and-graft-latent-batch!`): zero
;;;      mutation of `h-out-f32` on any `400`/`403`/`422` rejection; literal
;;;      `0-ULP` identity when `alpha == 0.0`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/hash-ops +fnv64-offset+ fnv64-u8vector-range)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u32-le! u8-ref-u32-le u8-put-u64-le! u8-ref-u64-le f32vector-copy)
        (only-in :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
                 flonum->f32-bits
                 f32-bits->flonum)
        (only-in :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
                 fnv64-u8vector
                 fnv64-string)
        (only-in :tao3k/kontinuum/runtime/residency/gdn-cartridge-row-quant-codec
                 gdn-hex64
                 gdn-fnv64-f32vector
                 gdn-u32-low)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-size host-storage-call-with-input-file host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-storage-file-info host-storage-path-expand host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-read-subu8vector! host-port-write-subu8vector!))

(export +kltc-version+
        +kltc-header-bytes+
        +kltc-trailer-bytes+
        +kltc-overhead-bytes+
        +kltc-max-thoughts+
        (struct-out latent-graft-adapter)
        (struct-out latent-capsule-rec)
        compute-lowrank-adapter-compression
        compute-handoff-tax-savings
        make-sealed-latent-graft-adapter
        verify-latent-graft-adapter-seal
        pack-latent-capsule-u8
        unpack-latent-capsule-u8
        save-latent-capsule-bin!
        load-latent-capsule-bin!
        project-and-graft-latent-batch! latent-thought-graft-bridge-fault-count reset-latent-thought-graft-bridge-fault-count!)
(def *latent-thought-graft-bridge-fault-count* (make-atomic-fxbox 0)) (def (latent-thought-graft-bridge-fault-count) => :fixnum (atomic-fxbox-ref *latent-thought-graft-bridge-fault-count* (memory-order acquire))) (def (reset-latent-thought-graft-bridge-fault-count!) => :void (atomic-fxbox-set! *latent-thought-graft-bridge-fault-count* 0 (memory-order release)) (void)) (def (%latent-thought-graft-bridge-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *latent-thought-graft-bridge-fault-count* 1 (memory-order relaxed)) #f)

(def +kltc-version+        1)
(def +kltc-header-bytes+   56)
(def +kltc-trailer-bytes+  8)
(def +kltc-overhead-bytes+ 64)
(def +kltc-max-thoughts+   64)
(def +kltc-max-bytes+      (* 16 1024 1024))
(def +u64-limit+           #x10000000000000000)

(defstruct latent-graft-adapter
  (adapter-id
   src-model
   dst-model
   d-src
   d-dst
   rank
   domain-tag
   policy-seal
   v-src-f32
   scale-f32
   u-dst-f32
   weight-seal-hex)
  final: #t transparent: #t)

(defstruct latent-capsule-rec
  (n-tokens
   dim
   domain-tag
   src-model-hash
   dst-model-hash
   policy-seal-hash
   payload-fnv64
   outer-fnv64
   payload-f32)
  final: #t transparent: #t)

;; Strict binary32 finiteness (rejects NaN, +/-Inf, and FP64 values overflowing binary32).
(def (%f32-val-finite? (x : :flonum)) => :boolean
  (and (flfinite? x)
       (not (= (bitwise-and (arithmetic-shift (flonum->f32-bits x) -23) #xFF) #xFF))))

(def (%f32vec-all-finite? (v : :f32vector)) => :boolean
  (let ((n (f32vector-length v)))
    (let lp ((i 0))
      (cond ((fx>= i n) #t)
            ((%f32-val-finite? (f32vector-ref v i)) (lp (fx+ i 1)))
            (else #f)))))

(def (%f32vec-clone (v : :f32vector)) (f32vector-copy v))

(def (%non-empty-str? x) => :boolean
  (and (string? x) (fx> (string-length x) 0)))

(def (%valid-u64-domain? d) => :boolean
  (and (integer? d) (exact? d) (> d 0) (< d +u64-limit+)))

;; Exact little-endian u32/u64 & FNV-64 range helpers (delegated to `Std.Ops`).
(def (%put-u32-le! (bv : :u8vector) (off : :fixnum) (val : :integer)) (u8-put-u32-le! bv off val))
(def (%get-u32-le  (bv : :u8vector) (off : :fixnum)) => :integer (:- (u8-ref-u32-le bv off) :integer))
(def (%put-u64-le! (bv : :u8vector) (off : :fixnum) (val : :integer)) (u8-put-u64-le! bv off val))
(def (%get-u64-le  (bv : :u8vector) (off : :fixnum)) => :integer (:- (u8-ref-u64-le bv off) :integer))
(def (%fnv64-u8-range (bv : :u8vector) (start : :fixnum) (end : :fixnum)) => :integer
  (:- (fnv64-u8vector-range bv start end) :integer))

(def (%adapter-seal-hex aid sm dm d-src d-dst r dom pseal vf sf uf) => :string
  (let* ((meta (string-append aid "|" sm "|" dm "|"
                              (number->string d-src) "|"
                              (number->string d-dst) "|"
                              (number->string r) "|"
                              (number->string dom) "|"
                              pseal))
         (h0 (fnv64-string meta))
         (h1 (gdn-fnv64-f32vector h0 vf))
         (h2 (gdn-fnv64-f32vector h1 sf))
         (h3 (gdn-fnv64-f32vector h2 uf)))
    (gdn-hex64 h3)))

;; Exact parameter & FP32 footprint savings of rank-r projector vs dense (d_src x d_dst).
(def (compute-lowrank-adapter-compression (d-src : :integer) (d-dst : :integer) (r : :integer))
  (let* ((dense-p (* d-src d-dst))
         (lr-p    (+ (* r (+ d-src d-dst)) r))
         (dense-b (* dense-p 4))
         (lr-b    (* lr-p 4))
         (ratio   (if (> lr-p 0) (/ (exact->inexact dense-p) (exact->inexact lr-p)) 0.0)))
    (hash ("d_src"             d-src)
          ("d_dst"             d-dst)
          ("rank"              r)
          ("dense_params"      dense-p)
          ("lowrank_params"    lr-p)
          ("dense_bytes_f32"   dense-b)
          ("lowrank_bytes_f32" lr-b)
          ("bytes_saved_f32"   (- dense-b lr-b))
          ("compression_ratio" ratio))))

;; Exact stop-tokenize-reprefill tax comparison vs zero-JSON KLTC v1 latent handoff.
(def (compute-handoff-tax-savings (n-thoughts : :integer)
                                  (d-src : :integer)
                                  (baseline-json-bytes : :integer)
                                  (baseline-reprefill-tokens : :integer)
                                  (d-dst : :integer)
                                  (n-layers : :integer))
  (let* ((payload-b (* n-thoughts d-src 4))
         (cap-b     (+ +kltc-overhead-bytes+ payload-b))
         ;; Conservative fp16 KV write estimate (2 tensors K+V * 2 bytes/elem per layer)
         (kv-saved  (* baseline-reprefill-tokens n-layers d-dst 4)))
    (hash ("n_thoughts"                  n-thoughts)
          ("d_src"                       d-src)
          ("capsule_overhead_bytes"      +kltc-overhead-bytes+)
          ("capsule_payload_bytes"       payload-b)
          ("capsule_bytes"               cap-b)
          ("json_bytes_emitted"          0)
          ("reprefill_tokens"            0)
          ("baseline_json_bytes"         baseline-json-bytes)
          ("baseline_reprefill_tokens"   baseline-reprefill-tokens)
          ("json_bytes_eliminated"       baseline-json-bytes)
          ("reprefill_tokens_eliminated" baseline-reprefill-tokens)
          ("est_kv_bytes_saved"          kv-saved))))

;; Construct an immutable, defensively copied, IEEE-754 FNV-64 sealed rank-r adapter.
;; Shapes: `v-src-f32` = `[rank * d-src]`, `scale-f32` = `[rank]`, `u-dst-f32` = `[d-dst * rank]`.
(def (make-sealed-latent-graft-adapter adapter-id src-model dst-model
                                       d-src d-dst rank
                                       domain-tag policy-seal
                                       v-src-f32 scale-f32 u-dst-f32)
  (cond
   ((or (not (%non-empty-str? adapter-id))
        (not (%non-empty-str? src-model))
        (not (%non-empty-str? dst-model))
        (not (%non-empty-str? policy-seal))
        (not (%valid-u64-domain? domain-tag)))
    (values #f 400 (hash ("error" "invalid-adapter-identity-or-domain"))))
   ((or (not (fixnum? d-src)) (fx<= d-src 0)
        (not (fixnum? d-dst)) (fx<= d-dst 0)
        (not (fixnum? rank))  (fx<= rank 0)
        (fx> rank d-src)      (fx> rank d-dst))
    (values #f 400 (hash ("error" "invalid-adapter-dimensions-or-rank"))))
   ((or (not (f32vector? v-src-f32))
        (not (f32vector? scale-f32))
        (not (f32vector? u-dst-f32))
        (not (fx= (f32vector-length v-src-f32) (fx* rank d-src)))
        (not (fx= (f32vector-length scale-f32) rank))
        (not (fx= (f32vector-length u-dst-f32) (fx* d-dst rank))))
    (values #f 400 (hash ("error" "adapter-weight-length-mismatch"))))
   ((or (not (%f32vec-all-finite? v-src-f32))
        (not (%f32vec-all-finite? scale-f32))
        (not (%f32vec-all-finite? u-dst-f32)))
    (values #f 422 (hash ("error" "non-finite-adapter-weight"))))
   (else
    (let* ((vc   (%f32vec-clone v-src-f32))
           (sc   (%f32vec-clone scale-f32))
           (uc   (%f32vec-clone u-dst-f32))
           (seal (%adapter-seal-hex adapter-id src-model dst-model
                                    d-src d-dst rank domain-tag policy-seal
                                    vc sc uc)))
      (values #t 200
              (make-latent-graft-adapter
                adapter-id src-model dst-model
                d-src d-dst rank domain-tag policy-seal
                vc sc uc seal))))))

(def (verify-latent-graft-adapter-seal (adp : latent-graft-adapter)) => :boolean
  (string=? (latent-graft-adapter-weight-seal-hex adp)
            (%adapter-seal-hex
              (latent-graft-adapter-adapter-id adp)
              (latent-graft-adapter-src-model adp)
              (latent-graft-adapter-dst-model adp)
              (latent-graft-adapter-d-src adp)
              (latent-graft-adapter-d-dst adp)
              (latent-graft-adapter-rank adp)
              (latent-graft-adapter-domain-tag adp)
              (latent-graft-adapter-policy-seal adp)
              (latent-graft-adapter-v-src-f32 adp)
              (latent-graft-adapter-scale-f32 adp)
              (latent-graft-adapter-u-dst-f32 adp))))

;; Pack `K` continuous latent thought vectors (`[K * dim]` binary32) into a
;; double-sealed `KLTC` v1 binary `u8vector` (`0` JSON bytes, `0` reprefill tokens).
(def (pack-latent-capsule-u8 payload-f32 n-tokens dim domain-tag
                             src-model dst-model policy-seal)
  (cond
   ((or (not (fixnum? n-tokens)) (fx<= n-tokens 0) (fx> n-tokens +kltc-max-thoughts+)
        (not (fixnum? dim)) (fx<= dim 0)
        (not (f32vector? payload-f32))
        (not (fx= (f32vector-length payload-f32) (fx* n-tokens dim))))
    (values #f 400 (hash ("error" "invalid-capsule-shape")) #f))
   ((or (not (%valid-u64-domain? domain-tag))
        (not (%non-empty-str? src-model))
        (not (%non-empty-str? dst-model))
        (not (%non-empty-str? policy-seal)))
    (values #f 400 (hash ("error" "invalid-capsule-seal-metadata")) #f))
   ((not (%f32vec-all-finite? payload-f32))
    (values #f 422 (hash ("error" "non-finite-latent-payload")) #f))
   (else
    (let* ((nelem   (fx* n-tokens dim))
           (pay-b   (fx* nelem 4))
           (tot-b   (fx+ +kltc-overhead-bytes+ pay-b))
           (tr-off  (fx+ +kltc-header-bytes+ pay-b))
           (bv      (make-u8vector tot-b 0))
           (sm-h    (fnv64-string src-model))
           (dm-h    (fnv64-string dst-model))
           (ps-h    (fnv64-string policy-seal))
           (pay-h   (gdn-fnv64-f32vector +fnv64-offset+ payload-f32)))
      ;; Magic "KLTC"
      (u8vector-set! bv 0 75)
      (u8vector-set! bv 1 76)
      (u8vector-set! bv 2 84)
      (u8vector-set! bv 3 67)
      (%put-u32-le! bv 4  +kltc-version+)
      (%put-u32-le! bv 8  n-tokens)
      (%put-u32-le! bv 12 dim)
      (%put-u64-le! bv 16 domain-tag)
      (%put-u64-le! bv 24 sm-h)
      (%put-u64-le! bv 32 dm-h)
      (%put-u64-le! bv 40 ps-h)
      (%put-u64-le! bv 48 pay-h)
      ;; Little-endian IEEE-754 binary32 payload (exact 0-ULP bits)
      (let lp ((i 0))
        (when (fx< i nelem)
          (%put-u32-le! bv (fx+ +kltc-header-bytes+ (fx* i 4))
                        (flonum->f32-bits (f32vector-ref payload-f32 i)))
          (lp (fx+ i 1))))
      ;; Outer FNV-64 seal covering header + full payload
      (let ((out-h (%fnv64-u8-range bv 0 tr-off)))
        (%put-u64-le! bv tr-off out-h)
        (values #t 200 bv
                (hash ("schema"            "kontinuum.kltc.v1")
                      ("n_tokens"          n-tokens)
                      ("dim"               dim)
                      ("capsule_bytes"     tot-b)
                      ("json_bytes_emitted" 0)
                      ("reprefill_tokens"  0)
                      ("domain_tag"        domain-tag)
                      ("payload_fnv64_hex" (gdn-hex64 pay-h))
                      ("outer_fnv64_hex"   (gdn-hex64 out-h)))))))))

;; Unpack and double-verify a `KLTC` v1 binary capsule (`400` bad framing,
;; `422` 1-bit tamper or NaN/Inf, `403` tenant/policy/model/`u32` collision).
(def (unpack-latent-capsule-u8 bv expected-domain expected-src-model
                               expected-dst-model expected-policy-seal)
  (cond
   ((or (not (%valid-u64-domain? expected-domain))
        (not (%non-empty-str? expected-src-model))
        (not (%non-empty-str? expected-dst-model))
        (not (%non-empty-str? expected-policy-seal)))
    (values #f 400 (hash ("error" "invalid-expected-seal-metadata"))))
   ((or (not (u8vector? bv))
        (fx< (u8vector-length bv) +kltc-overhead-bytes+))
    (values #f 400 (hash ("error" "truncated-kltc-capsule"))))
   ((not (and (fx= (u8vector-ref bv 0) 75)
              (fx= (u8vector-ref bv 1) 76)
              (fx= (u8vector-ref bv 2) 84)
              (fx= (u8vector-ref bv 3) 67)
              (= (%get-u32-le bv 4) +kltc-version+)))
    (values #f 400 (hash ("error" "bad-kltc-magic-or-version"))))
   (else
    (let* ((ntok  (%get-u32-le bv 8))
           (dim   (%get-u32-le bv 12))
           (blen  (u8vector-length bv)))
      (if (or (<= ntok 0) (> ntok +kltc-max-thoughts+)
              (<= dim 0)
              (not (= blen (+ +kltc-overhead-bytes+ (* ntok dim 4)))))
        (values #f 400 (hash ("error" "kltc-length-mismatch")))
        (let* ((tr-off   (fx- blen +kltc-trailer-bytes+))
               (stored-o (%get-u64-le bv tr-off))
               (calc-o   (%fnv64-u8-range bv 0 tr-off)))
          (if (not (= stored-o calc-o))
            (values #f 422 (hash ("error" "outer-seal-tampered")))
            (let* ((dom      (%get-u64-le bv 16))
                   (sm-h     (%get-u64-le bv 24))
                   (dm-h     (%get-u64-le bv 32))
                   (ps-h     (%get-u64-le bv 40))
                   (stored-p (%get-u64-le bv 48))
                   (nelem    (fx* ntok dim))
                   (out-f32  (make-f32vector nelem 0.0)))
              (let lp ((i 0))
                (if (fx>= i nelem)
                  (let ((calc-p (gdn-fnv64-f32vector +fnv64-offset+ out-f32)))
                    (cond
                     ((not (= stored-p calc-p))
                      (values #f 422 (hash ("error" "inner-payload-seal-tampered"))))
                     ((or (not (= dom expected-domain))
                          (not (= sm-h (fnv64-string expected-src-model)))
                          (not (= dm-h (fnv64-string expected-dst-model)))
                          (not (= ps-h (fnv64-string expected-policy-seal))))
                      (values #f 403
                              (hash ("error" "capsule-tenant-policy-or-model-mismatch")
                                    ("u32_domain_collided"
                                     (and (not (= dom expected-domain))
                                          (= (gdn-u32-low dom) (gdn-u32-low expected-domain)))))))
                     (else
                      (values #t 200
                              (make-latent-capsule-rec
                                ntok dim dom sm-h dm-h ps-h stored-p stored-o out-f32)))))
                  (let* ((bits (%get-u32-le bv (fx+ +kltc-header-bytes+ (fx* i 4))))
                         (exp8 (bitwise-and (arithmetic-shift bits -23) #xFF)))
                    (if (= exp8 #xFF)
                      (values #f 422 (hash ("error" "non-finite-capsule-payload")))
                      (begin
                        (f32vector-set! out-f32 i (f32-bits->flonum bits))
                        (lp (fx+ i 1)))))))))))))))

(def %ltgb-tmp-seq-b (make-atomic-fxbox 0))

;; Atomic cross-PID & cross-thread binary capsule write via PID+seq temp + rename (`path-expand`).
(def (save-latent-capsule-bin! (path : :string) (bv : :u8vector))
  (let* ((dest (host-storage-path-expand path))
         (seq  (fx+ 1 (atomic-fxbox-fetch-add! %ltgb-tmp-seq-b 1 'acquire-release)))
         (tmp  (string-append dest ".ltgb." (number->string (host-process-current-pid)) "." (number->string seq) ".tmp"))
         (len  (u8vector-length bv))
         (ok?  #f))
    (try
      (host-storage-call-with-output-file (list path: tmp truncate: #t)
        (lambda (port)
          (host-port-write-subu8vector! bv 0 len port)
          (force-output port)))
      (host-storage-rename-file tmp dest)
      (set! ok? #t)
      (values #t 200 (hash ("path" dest) ("bytes_written" len) ("json_bytes_emitted" 0)))
      (finally
        (unless ok?
          (with-catch %latent-thought-graft-bridge-record-fault-false!
            (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp)))))))))

;; Cross-PID binary capsule read & double-seal verify (`404` if missing, `413` if oversized).
(def (load-latent-capsule-bin! (path : :string) expected-domain expected-src-model
                               expected-dst-model expected-policy-seal)
  (let ((dest (host-storage-path-expand path)))
    (with-catch
      (lambda (_) (values #f 404 (hash ("error" "capsule-file-not-found") ("path" dest))))
      (lambda ()
        (if (not (host-storage-file-exists? dest))
          (values #f 404 (hash ("error" "capsule-file-not-found") ("path" dest)))
          (let ((sz (host-file-info-size (host-storage-file-info dest))))
            (if (> sz +kltc-max-bytes+)
              (values #f 413 (hash ("error" "capsule-file-too-large")
                                   ("size_bytes" sz)
                                   ("max_bytes" +kltc-max-bytes+)))
              (let* ((bv (make-u8vector sz 0))
                     (rd (host-storage-call-with-input-file dest
                           (lambda (port) (host-port-read-subu8vector! bv 0 sz port)))))
                (if (not (= rd sz))
                  (values #f 400 (hash ("error" "short-capsule-read")))
                  (unpack-latent-capsule-u8
                    bv expected-domain expected-src-model expected-dst-model expected-policy-seal))))))))))

;; Atomic two-stage rank-r cross-model latent projection & gated residual graft:
;;   `h_out[t] = h_base[t] + alpha * gate(U_dst * diag(s) * (V_src^T * norm(x[t])), max_norm)`
;; Guarantees ZERO mutation of `h-out-f32` on any `400`/`403`/`422` failure, and
;; literal `0-ULP` identity (`h_out == h_base`) when `alpha == 0.0`.
(def (project-and-graft-latent-batch! (adp : latent-graft-adapter)
                                      (cap : latent-capsule-rec)
                                      (h-base-f32 : :f32vector)
                                      (h-out-f32 : :f32vector)
                                      req-domain
                                      req-policy-seal
                                      alpha: (alpha 1.0)
                                      rms-eps: (rms-eps 1.0e-5)
                                      rms-norm?: (rms-norm? #t)
                                      max-norm: (max-norm 100.0)
                                      norm-mode: (norm-mode 'clamp))
  (let* ((adp-dom (latent-graft-adapter-domain-tag adp))
         (adp-pol (latent-graft-adapter-policy-seal adp))
         (adp-sm  (latent-graft-adapter-src-model adp))
         (adp-dm  (latent-graft-adapter-dst-model adp))
         (d-src   (:- (latent-graft-adapter-d-src adp) :fixnum))
         (d-dst   (:- (latent-graft-adapter-d-dst adp) :fixnum))
         (rank    (:- (latent-graft-adapter-rank adp) :fixnum))
         (ntok    (:- (latent-capsule-rec-n-tokens cap) :fixnum))
         (cdim    (:- (latent-capsule-rec-dim cap) :fixnum)))
    (cond
     ((not (verify-latent-graft-adapter-seal adp))
      (values #f 422 (hash ("error" "adapter-seal-tampered") ("mutated" #f))))
     ((not (= (gdn-fnv64-f32vector +fnv64-offset+ (latent-capsule-rec-payload-f32 cap))
              (latent-capsule-rec-payload-fnv64 cap)))
      ;; Re-verify inner payload seal before grafting to block post-unpack in-memory tampering.
      (values #f 422 (hash ("error" "capsule-payload-seal-tampered") ("mutated" #f))))
     ((or (not (%valid-u64-domain? req-domain))
          (not (%non-empty-str? req-policy-seal)))
      (values #f 400 (hash ("error" "invalid-request-domain-or-policy") ("mutated" #f))))
     ((or (not (= req-domain adp-dom))
          (not (= (latent-capsule-rec-domain-tag cap) adp-dom))
          (not (string=? req-policy-seal adp-pol))
          (not (= (latent-capsule-rec-policy-seal-hash cap) (fnv64-string adp-pol)))
          (not (= (latent-capsule-rec-src-model-hash cap) (fnv64-string adp-sm)))
          (not (= (latent-capsule-rec-dst-model-hash cap) (fnv64-string adp-dm))))
      (values #f 403
              (hash ("error" "graft-tenant-policy-or-model-mismatch")
                    ("u32_domain_collided"
                     (or (and (not (= req-domain adp-dom))
                              (= (gdn-u32-low req-domain) (gdn-u32-low adp-dom)))
                         (and (not (= (latent-capsule-rec-domain-tag cap) adp-dom))
                              (= (gdn-u32-low (latent-capsule-rec-domain-tag cap))
                                 (gdn-u32-low adp-dom)))))
                    ("mutated" #f))))
     ((or (not (fx= cdim d-src))
          (not (fx= (f32vector-length h-base-f32) (fx* ntok d-dst)))
          (not (fx= (f32vector-length h-out-f32)  (fx* ntok d-dst)))
          (not (flonum? alpha))   (not (%f32-val-finite? alpha))
          (not (flonum? rms-eps)) (not (flfinite? rms-eps)) (fl<= rms-eps 0.0)
          (not (flonum? max-norm)) (not (flfinite? max-norm)) (fl<= max-norm 0.0)
          (not (or (eq? norm-mode 'clamp) (eq? norm-mode 'reject))))
      (values #f 400 (hash ("error" "invalid-graft-shape-or-gate-params") ("mutated" #f))))
     ((or (not (%f32vec-all-finite? h-base-f32))
          (not (%f32vec-all-finite? (latent-capsule-rec-payload-f32 cap))))
      (values #f 422 (hash ("error" "non-finite-graft-input") ("mutated" #f))))
     ((fl= alpha 0.0)
      (let ((tot (fx* ntok d-dst)))
        (let lp ((i 0))
          (when (fx< i tot)
            (f32vector-set! h-out-f32 i (f32vector-ref h-base-f32 i))
            (lp (fx+ i 1))))
        (values #t 200
                (hash ("adapter_id"         (latent-graft-adapter-adapter-id adp))
                      ("src_model"          adp-sm)
                      ("dst_model"          adp-dm)
                      ("n_tokens"           ntok)
                      ("d_src"              d-src)
                      ("d_dst"              d-dst)
                      ("rank"               rank)
                      ("alpha"              0.0)
                      ("max_raw_norm"       0.0)
                      ("max_gated_norm"     0.0)
                      ("clamped_rows"       0)
                      ("zero_ulp_noop"      #t)
                      ("json_bytes_emitted" 0)
                      ("reprefill_tokens"   0)
                      ("compression"        (compute-lowrank-adapter-compression d-src d-dst rank))))))
     (else
      (let* ((pay    (latent-capsule-rec-payload-f32 cap))
             (vf     (latent-graft-adapter-v-src-f32 adp))
             (sf     (latent-graft-adapter-scale-f32 adp))
             (uf     (latent-graft-adapter-u-dst-f32 adp))
             (xnorm  (make-f32vector d-src 0.0))
             (zbuf   (make-f32vector rank 0.0))
             (dbuf   (make-f32vector d-dst 0.0))
             (staged (make-f32vector (fx* ntok d-dst) 0.0))
             (inv-d  (fl/ 1.0 (exact->inexact d-src))))
        (let row-lp ((t 0) (max-raw 0.0) (max-gat 0.0) (clamped 0))
          (if (fx>= t ntok)
            (let ((tot (fx* ntok d-dst)))
              (let c-lp ((i 0))
                (when (fx< i tot)
                  (f32vector-set! h-out-f32 i (f32vector-ref staged i))
                  (c-lp (fx+ i 1))))
              (values #t 200
                      (hash ("adapter_id"         (latent-graft-adapter-adapter-id adp))
                            ("src_model"          adp-sm)
                            ("dst_model"          adp-dm)
                            ("n_tokens"           ntok)
                            ("d_src"              d-src)
                            ("d_dst"              d-dst)
                            ("rank"               rank)
                            ("alpha"              alpha)
                            ("max_raw_norm"       max-raw)
                            ("max_gated_norm"     max-gat)
                            ("clamped_rows"       clamped)
                            ("zero_ulp_noop"      #f)
                            ("json_bytes_emitted" 0)
                            ("reprefill_tokens"   0)
                            ("compression"        (compute-lowrank-adapter-compression d-src d-dst rank)))))
            (let* ((xoff (fx* t d-src))
                   (ooff (fx* t d-dst))
                   (inv-r
                     (if rms-norm?
                       (let sq-lp ((j 0) (ss 0.0))
                         (if (fx>= j d-src)
                           (fl/ 1.0 (flsqrt (fl+ (fl* ss inv-d) rms-eps)))
                           (let ((xv (f32vector-ref pay (fx+ xoff j))))
                             (sq-lp (fx+ j 1) (fl+ ss (fl* xv xv))))))
                       1.0)))
              ;; Normalize input vector into xnorm
              (let n-lp ((j 0))
                (when (fx< j d-src)
                  (f32vector-set! xnorm j (fl* (f32vector-ref pay (fx+ xoff j)) inv-r))
                  (n-lp (fx+ j 1))))
              ;; Stage 1: z[k] = s[k] * dot(V[k, :], xnorm)
              (let k-lp ((k 0))
                (when (fx< k rank)
                  (let ((voff (fx* k d-src)))
                    (let j-lp ((j 0) (acc 0.0))
                      (if (fx>= j d-src)
                        (f32vector-set! zbuf k (fl* (f32vector-ref sf k) acc))
                        (j-lp (fx+ j 1)
                              (fl+ acc (fl* (f32vector-ref vf (fx+ voff j))
                                            (f32vector-ref xnorm j)))))))
                  (k-lp (fx+ k 1))))
              ;; Stage 2: delta[i] = dot(U[i, :], z) and accumulate squared L2 norm
              (let ((d-ss
                      (let i-lp ((i 0) (ss 0.0))
                        (if (fx>= i d-dst)
                          ss
                          (let ((uoff (fx* i rank)))
                            (let k-lp ((k 0) (acc 0.0))
                              (if (fx>= k rank)
                                (begin
                                  (f32vector-set! dbuf i acc)
                                  (i-lp (fx+ i 1) (fl+ ss (fl* acc acc))))
                                (k-lp (fx+ k 1)
                                      (fl+ acc (fl* (f32vector-ref uf (fx+ uoff k))
                                                    (f32vector-ref zbuf k)))))))))))
                (let ((l2 (if (flfinite? d-ss) (flsqrt d-ss) +inf.0)))
                  (cond
                   ((not (flfinite? l2))
                    (values #f 422 (hash ("error" "non-finite-projected-latent") ("row" t) ("mutated" #f))))
                   ((and (fl> l2 max-norm) (eq? norm-mode 'reject))
                    (values #f 422 (hash ("error" "latent-norm-exceeds-ceiling")
                                         ("row" t)
                                         ("raw_norm" l2)
                                         ("max_norm" max-norm)
                                         ("mutated" #f))))
                   (else
                    (let* ((did-clamp? (fl> l2 max-norm))
                           (gscale     (if did-clamp? (fl/ max-norm l2) 1.0))
                           (gnorm      (if did-clamp? max-norm l2))
                           (a-g        (fl* alpha gscale)))
                      (let w-lp ((i 0))
                        (if (fx>= i d-dst)
                          (row-lp (fx+ t 1)
                                  (if (fl> l2 max-raw) l2 max-raw)
                                  (if (fl> gnorm max-gat) gnorm max-gat)
                                  (if did-clamp? (fx+ clamped 1) clamped))
                          (let ((nv (fl+ (f32vector-ref h-base-f32 (fx+ ooff i))
                                         (fl* a-g (f32vector-ref dbuf i)))))
                            (if (not (%f32-val-finite? nv))
                              (values #f 422 (hash ("error" "non-finite-grafted-output")
                                                   ("row" t) ("mutated" #f)))
                              (begin
                                (f32vector-set! staged (fx+ ooff i) nv)
                                (w-lp (fx+ i 1))))))))))))))))))))
