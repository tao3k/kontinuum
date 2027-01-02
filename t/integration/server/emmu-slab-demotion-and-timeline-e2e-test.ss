;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 63 End-to-End Integration Suite (`emmu-slab-demotion-and-timeline-e2e-test.ss`):
;;;   1. Single-active-slab lazy `FP32 -> FP16 -> Q8_0 INT8` demotion via real C11
;;;      `quantize-emmu-int8-kv-slab!`, `O(bt*hd)` block scratch peak vs full FP32
;;;      re-materialization, strict `<` GPU QSBR release (`==` blocked, `+1` freed),
;;;      and DRAM reduction vs naive triple-residency (`7 B/elem`).
;;;   2. Irreversible lossy upward promotion denial, fail-closed NaN rejection without
;;;      mutating active slab, sink/local anchor protection, and sanctioned `.reset-fp32-slab!`.
;;;   3. Live 5-stage SSE-guarded hybrid OOPP wave driven by `"kv_slab_governor"` across
;;;      real C11 FP32 (`ADR-0096`), FP16 (`ADR-0101`), and `Q8_0` INT8 I8MM (`ADR-0102`)
;;;      + persistent `quant-recovery` LoRA when pressure recovers after demotion +
;;;      post-Stage-2 SSE disconnect leaving GDN `S_0` `0-ULP` untouched.
;;;   4. Joint atomic Session-Timeline Rewind x `Delta-Strata` FNV-64 policy-seal binding:
;;;      zero noisy-neighbor drift, `409` on adapter swap, `409` on 1-ULP weight-only swap
;;;      with identical `(bundle_id, rank, norm_bps)`, explicit counterfactual branch with
;;;      signed `branch_edges`, exact rewind restoration after swapping original weights back,
;;;      and `403` cross-tenant denial.
;;;   5. Double-sealed atomic disk persistence (`.save-disk!` / `.load-disk!`): exact
;;;      cross-instance reload + 1-byte tamper rejected fail-closed (`422`) without
;;;      mutating live timelines.
;;;   6. Live TCP loopback HTTP `408 Request Timeout` slowloris defense (idle socket,
;;;      partial header, stalled mid-body) + concurrent healthy `/v1/timelines/*`
;;;      request via `extra-router:` IoC composition.

(import
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime :std/test
        :std/encoding/json
        :std/misc/ports
        :std/os/pid
        :clan/poo/object
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/wave-plan-compiler
        :tao3k/kontinuum/runtime/wave-compiler/heterogeneous-wave-graph
        :tao3k/kontinuum/runtime/wave-compiler/vocab-wave-compiler
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler
        :tao3k/kontinuum/runtime/emmu-kv/wave-executor
        :tao3k/kontinuum/runtime/emmu-kv/half-precision-kv-executor
        :tao3k/kontinuum/runtime/emmu-kv/int-matmul-kv-executor
        :tao3k/kontinuum/std/lease/moe-exfold-tripath
        :tao3k/kontinuum/runtime/residency/quantized-delta-strata
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/runtime/residency/emmu-slab-demotion-governor
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/hybrid-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/rest
        :tao3k/kontinuum/runtime/residency/features/delta-strata-control/control-plane
        :tao3k/kontinuum/runtime/residency/features/oopp-wave-sync/wave-sync
        :tao3k/kontinuum/runtime/residency/features/policy-timeline/timeline
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/timeline-binding
        :std/sync/atomic)

(export emmu-slab-demotion-and-timeline-e2e-test)

(def %jopts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%jenc obj)
  (let ((sp (open-output-string))) (write-json sp obj) (get-output-string sp)))

(def (%jdec s)
  (read-json (open-input-string s) %jopts))

(def (%synth-f32 n seed scale)
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let* ((nx (modulo (+ (* st 1103515245) 12345) 2147483648))
               (u  (- (/ (exact->inexact (modulo nx 2001)) 1000.0) 1.0)))
          (f32vector-set! v i (* u scale))
          (lp (fx+ i 1) nx))))
    v))

(def (%synth-f32-range n seed lo hi)
  (let ((v (make-f32vector n 0.0)) (span (- hi lo)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let* ((nx (modulo (+ (* st 1103515245) 12345) 2147483648))
               (u  (/ (exact->inexact (modulo nx 10001)) 10000.0)))
          (f32vector-set! v i (+ lo (* u span)))
          (lp (fx+ i 1) nx))))
    v))

(def (%synth-q4k M K seed)
  (let* ((nb (fxquotient K 256))
         (v  (make-u8vector (* M nb 144) 0)))
    (let lp ((i 0) (st seed))
      (when (fx< i (u8vector-length v))
        (let ((nx (modulo (+ (* st 1103515245) 12345) 2147483648)))
          (u8vector-set! v i (fxand nx #x3F))
          (lp (fx+ i 1) nx))))
    v))

(def (%synth-q6k V K seed)
  (let* ((nb (fxquotient K 256))
         (v  (make-u8vector (* V nb 210) 0)))
    (let lp ((i 0) (st seed))
      (when (fx< i (u8vector-length v))
        (let ((nx (modulo (+ (* st 1103515245) 12345) 2147483648)))
          (u8vector-set! v i (fxand nx #x3F))
          (lp (fx+ i 1) nx))))
    v))

(def (%f32-copy src)
  (let* ((n (f32vector-length src))
         (dst (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n) (f32vector-set! dst i (f32vector-ref src i)) (lp (fx+ i 1))))
    dst))

(def (%f32-exact-eq? a b)
  (let ((n (f32vector-length a)))
    (and (= n (f32vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i n) #t)
                 ((not (= (flonum->f32-bits (f32vector-ref a i))
                          (flonum->f32-bits (f32vector-ref b i)))) #f)
                 (else (lp (fx+ i 1))))))))

(def (%f32-all-finite? v)
  (let ((n (f32vector-length v)))
    (let lp ((i 0))
      (cond ((fx>= i n) #t)
            ((or (flnan? (f32vector-ref v i)) (flinfinite? (f32vector-ref v i))) #f)
            (else (lp (fx+ i 1)))))))

(def (%f32-max-abs-diff a b)
  (let ((n (f32vector-length a)))
    (let lp ((i 0) (mx 0.0))
      (if (fx>= i n) mx
        (lp (fx+ i 1) (flmax mx (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))))))

(def (%make-tmp-dir (prefix : :string))
  (path-expand
    (string-append prefix "-" (number->string (getpid)))
    (or (getenv "TMPDIR" #f) "/tmp")))

(def (%rm-rf-dir dir)
  (when (file-exists? dir)
    (for-each
      (lambda (name)
        (let ((p (path-expand name dir)))
          (with-catch void (lambda () (delete-file p)))))
      (with-catch (lambda (_) '()) (lambda () (directory-files dir))))
    (with-catch void (lambda () (delete-directory dir)))))

(def (%write-tiny-peft! dir rank d-in d-out a-vec b-vec)
  (write-peft-adapter-package!
    dir
    (list (hash ("prefix" "base_model.model.model.layers.0.self_attn.o_proj")
                ("dtype" "F32")
                ("rank" rank)
                ("d_in" d-in)
                ("d_out" d-out)
                ("a_f32" a-vec)
                ("b_f32" b-vec)))
    default-rank: rank
    default-alpha: (exact->inexact rank)
    target-modules: '("o_proj")))

(def (%read-http-resp cli)
  (let ((chunks '()))
    (let lp ()
      (let* ((buf (make-u8vector 4096 0))
             (got (read-subu8vector buf 0 4096 cli)))
        (when (and (integer? got) (> got 0))
          (set! chunks (cons (subu8vector buf 0 got) chunks))
          (lp))))
    (let* ((ordered (reverse chunks))
           (total   (apply + (map u8vector-length ordered)))
           (all     (make-u8vector total 0)))
      (let cp ((xs ordered) (off 0))
        (when (pair? xs)
          (let* ((c (car xs)) (cn (u8vector-length c)))
            (let ilp ((i 0))
              (when (fx< i cn)
                (u8vector-set! all (fx+ off i) (u8vector-ref c i))
                (ilp (fx+ i 1))))
            (cp (cdr xs) (fx+ off cn)))))
      (let* ((sep (let slp ((i 0))
                    (cond
                     ((fx> (fx+ i 4) total) #f)
                     ((and (fx= (u8vector-ref all i) 13)
                           (fx= (u8vector-ref all (fx+ i 1)) 10)
                           (fx= (u8vector-ref all (fx+ i 2)) 13)
                           (fx= (u8vector-ref all (fx+ i 3)) 10)) i)
                     (else (slp (fx+ i 1))))))
             (hstr (if sep (bytes->string (subu8vector all 0 sep)) (bytes->string all)))
             (bstr (if sep (bytes->string (subu8vector all (fx+ sep 4) total)) ""))
             (sp1  (let flp ((i 0))
                     (cond ((fx>= i (string-length hstr)) 0)
                           ((char=? (string-ref hstr i) #\space) (fx+ i 1))
                           (else (flp (fx+ i 1))))))
             (code (or (and (<= (+ sp1 3) (string-length hstr))
                            (string->number (substring hstr sp1 (+ sp1 3))))
                       0)))
        (values code bstr)))))

(def (%http-json port method path obj)
  (let* ((body (if obj (%jenc obj) ""))
         (bb   (string->bytes body))
         (req  (string->bytes
                 (string-append method " " path " HTTP/1.1\r\n"
                                "Host: 127.0.0.1\r\n"
                                "Content-Type: application/json\r\n"
                                "Content-Length: " (number->string (u8vector-length bb)) "\r\n"
                                "Connection: close\r\n\r\n")))
         (cli  (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (unwind-protect
      (begin
        (write-subu8vector req 0 (u8vector-length req) cli)
        (when (> (u8vector-length bb) 0)
          (write-subu8vector bb 0 (u8vector-length bb) cli))
        (force-output cli)
        (let-values (((code bstr) (%read-http-resp cli)))
          (values code (if (> (string-length bstr) 0) (%jdec bstr) #f))))
      (with-catch void (lambda () (close-port cli))))))

(def emmu-slab-demotion-and-timeline-e2e-test
  (test-suite "Phase 63: Lazy EMMU Slab Demotion + Policy-Bound Timeline + REST 408"

    (test-case "1. Lazy single-slab FP32 -> FP16 -> Q8_0 INT8 demotion + strict < GPU QSBR + scratch peak bound"
      (let* ((nkv 2) (nb 8) (bt 16) (hd 32)
             (per-side (* nkv nb bt hd))
             (elems-kv (* 2 per-side))
             (kf (%synth-f32 per-side 101 0.5))
             (vf (%synth-f32 per-side 107 0.4))
             (gov (make-emmu-slab-demotion-governor nkv nb bt hd kf vf n-sink: 1 n-local: 1))
             (s0  (.call gov .telemetry-snapshot)))
        ;; At rest in FP32: 4 B/elem strictly < 7 B/elem triple-residency!
        (check (hash-get s0 "active_tier") => 'fp32)
        (check (hash-get s0 "active_slabs") => 1)
        (check (hash-get s0 "retired_slabs") => 0)
        (check (hash-get s0 "active_payload_bytes") => (* elems-kv 4))
        (check (< (hash-get s0 "resident_bytes") (hash-get s0 "triple_residency_bytes")) => #t)
        ;; Lazy demote FP32 -> FP16 at epoch 5
        (let-values (((ok1 rsn1 s1) (.call gov .demote-to! 'fp16 5)))
          (check ok1 => #t)
          (check rsn1 => 'demoted-fp32-to-fp16)
          (check (hash-get s1 "active_tier") => 'fp16)
          (check (hash-get s1 "active_payload_bytes") => (* elems-kv 2))
          (check (hash-get s1 "retired_slabs") => 1)
          (check (hash-get s1 "retired_bytes") => (* elems-kv 4))
          ;; Overlap during transition: 4 + 2 = 6 B/elem < 7 B/elem triple-residency!
          (check (< (hash-get s1 "resident_bytes") (hash-get s1 "triple_payload_bytes")) => #t))
        ;; Strict `<` GPU QSBR: fence == 5 MUST BLOCK reclamation!
        (let ((r-eq (.call gov .reclaim-retired! 5)))
          (check (hash-get r-eq "reclaimed_slabs") => 0)
          (check (hash-get r-eq "qsbr_blocked_slabs") => 1)
          (check (hash-get r-eq "retired_slabs") => 1))
        ;; Fence == 6 (`5 < 6`): RECLAIMED -> post-drain 1 active slab (2x cut vs FP32)!
        (let ((r-ok (.call gov .reclaim-retired! 6)))
          (check (hash-get r-ok "reclaimed_slabs") => 1)
          (check (hash-get r-ok "reclaimed_bytes") => (* elems-kv 4))
          (check (hash-get r-ok "retired_slabs") => 0)
          (check (hash-get r-ok "resident_bytes") => (* elems-kv 2)))
        ;; Lazy demote FP16 -> Q8_0 INT8 via real C11 kernel with 1-block scratch!
        (let-values (((ok2 rsn2 s2) (.call gov .demote-to! 'int8 9)))
          (check ok2 => #t)
          (check rsn2 => 'demoted-fp16-to-int8)
          (check (hash-get s2 "active_tier") => 'int8)
          (check (hash-get s2 "active_payload_bytes") => elems-kv)
          ;; Scratch is O(bt * hd), strictly smaller than full-slab FP32 re-materialization!
          (check (< (hash-get s2 "last_scratch_bytes") (* per-side 4)) => #t)
          (check (hash-get s2 "retired_slabs") => 1))
        (let ((r2 (.call gov .reclaim-retired! 10)))
          (check (hash-get r2 "reclaimed_slabs") => 1)
          (check (hash-get r2 "retired_slabs") => 0)
          ;; Exact 4x payload DRAM cut vs FP32 and 7x vs triple-residency!
          (check (hash-get r2 "active_payload_bytes") => elems-kv)
          (check (= (* (hash-get r2 "active_payload_bytes") 4) (hash-get r2 "fp32_bytes")) => #t)
          ;; Plane-A bounds lazily computed and non-#f
          (let ((pa (.call gov .plane-a-bounds)))
            (check (u16vector? (hash-get pa "k_min_u16")) => #t)
            (check (u16vector? (hash-get pa "k_max_u16")) => #t)))
        ;; Exact 0-bit parity: block-scratch `fp16 -> int8` == direct full-slab C11 `fp32 -> int8`
        ;; on FP16-exact dyadic values!
        (let* ((kdy (make-f32vector per-side 0.0))
               (vdy (make-f32vector per-side 0.125))
               (vals (vector 0.25 -0.5 0.125 0.75 -0.25 1.0 -0.125 0.5)))
          (let lp ((i 0))
            (when (fx< i per-side)
              (f32vector-set! kdy i (vector-ref vals (fxand i 7)))
              (lp (fx+ i 1))))
          (let ((g-step (make-emmu-slab-demotion-governor nkv nb bt hd kdy vdy))
                (g-dir  (make-emmu-slab-demotion-governor nkv nb bt hd kdy vdy)))
            (.call g-step .demote-to! 'fp16 1)
            (.call g-step .demote-to! 'int8 2)
            (.call g-dir  .demote-to! 'int8 1)
            (let ((ss (.call g-step .active-slab))
                  (sd (.call g-dir  .active-slab)))
              (check (equal? (hash-get ss "k_u8") (hash-get sd "k_u8")) => #t)
              (check (%f32-exact-eq? (hash-get ss "k_scales") (hash-get sd "k_scales")) => #t)
              (check (equal? (hash-get ss "v_u8") (hash-get sd "v_u8")) => #t)
              (check (%f32-exact-eq? (hash-get ss "v_scales") (hash-get sd "v_scales")) => #t))))))

    (test-case "2. Lossy promotion denial, NaN fail-closed rejection, anchor protection & reset-fp32"
      (let* ((nkv 1) (nb 4) (bt 8) (hd 16)
             (sz (* nkv nb bt hd))
             (kf (%synth-f32 sz 211 0.3))
             (vf (%synth-f32 sz 223 0.3)))
        ;; Anchor block (sink=0 or local=3) CANNOT be masked as cold!
        (check-exception
          (make-emmu-slab-demotion-governor nkv nb bt hd kf vf n-sink: 1 n-local: 1 cold-blocks: '(0))
          true)
        (check-exception
          (make-emmu-slab-demotion-governor nkv nb bt hd kf vf n-sink: 1 n-local: 1 cold-blocks: '(3))
          true)
        ;; NaN in active block fails closed WITHOUT mutating active tier or retiring slab!
        (let ((kbad (%f32-copy kf)))
          (f32vector-set! kbad 7 +nan.0)
          (let ((gbad (make-emmu-slab-demotion-governor nkv nb bt hd kbad vf n-sink: 1 n-local: 1)))
            (let-values (((ok? rsn sn) (.call gbad .demote-to! 'fp16 1)))
              (check ok? => #f)
              (check rsn => 'non-finite-slab)
              (check (hash-get sn "active_tier") => 'fp32)
              (check (hash-get sn "retired_slabs") => 0))))
        ;; Irreversible lossy upward promotion denied; reset-fp32 restores safely via QSBR.
        (let ((gov (make-emmu-slab-demotion-governor nkv nb bt hd kf vf n-sink: 1 n-local: 1)))
          (let-values (((ok1 _r _s) (.call gov .demote-to! 'int8 2)))
            (check ok1 => #t))
          (let-values (((up1 r1 _) (.call gov .demote-to! 'fp16 3)))
            (check up1 => #f)
            (check r1 => 'irreversible-lossy-promotion-denied))
          (let-values (((up2 r2 _) (.call gov .demote-to! 'fp32 3)))
            (check up2 => #f)
            (check r2 => 'irreversible-lossy-promotion-denied))
          (check (.call gov .reachable-backends)
                 => '(int8-i8mm-kv-2d-super32 mixed-q8-q4-kv-2d-super32))
          ;; Fresh lossless re-prefill via .reset-fp32-slab! retires old int8 slab to QSBR.
          (let-values (((rok rrsn rsn) (.call gov .reset-fp32-slab! kf vf 4)))
            (check rok => #t)
            (check rrsn => 'reset-to-fp32)
            (check (hash-get rsn "active_tier") => 'fp32)
            (check (hash-get rsn "retired_slabs") => 2)))))

    (test-case "3. Live 5-stage SSE-guarded hybrid OOPP wave driven by single-slab governor (FP32 -> FP16 -> INT8)"
      (let* ((pool (create-worker-slab-pool 9))
             (mode (if (substrate-has-i8mm?) +i8mm-mode-smmla+ +i8mm-mode-scalar+))
             (nh 8) (T 4) (dk 32) (dv 32)
             (g-s0 (%synth-f32 (* nh dk dv) 307 0.1))
             (g-q  (%synth-f32 (* nh T dk) 311 0.2))
             (g-k  (%synth-f32 (* nh T dk) 313 0.2))
             (g-v  (%synth-f32 (* nh T dv) 317 0.2))
             (g-a  (%synth-f32-range (* nh T) 331 0.75 0.92))
             (g-b  (%synth-f32-range (* nh T) 337 0.08 0.20))
             (B 4) (nq 8) (nkv 2) (nb 16) (nk 4) (bt 16) (hd 32) (H (* nq hd))
             (kv-sz (* nkv nb bt hd))
             (a-q   (make-f32vector (* B H) 0.25))
             (a-k32 (make-f32vector kv-sz 0.25))
             (a-v32 (make-f32vector kv-sz 0.125))
             (kmin  (make-u16vector (* nkv nb hd) (flonum->f16-bits -0.05)))
             (kmax  (make-u16vector (* nkv nb hd) (flonum->f16-bits 0.05)))
             (bdom  (make-u32vector (* nkv nb) 42))
             (bseq  (make-u32vector (* nkv nb) 4))
             (a-rd  (make-u32vector B 42))
             (a-kp  (u32vector 0 1 14 15))
             (a-vis (make-u8vector (* B nk) 1))
             (M-ffn 64) (V 512) (C 16)
             (f-x   (%synth-f32 (* B H) 347 0.3))
             (f-w   (%synth-q4k M-ffn H 349))
             (v-x   (%synth-f32 (* B H) 353 0.5))
             (v-wn  (%synth-f32 H 359 0.8))
             (v-w   (%synth-q6k V H 367))
             (v-cnd (make-u32vector C 0))
             (pre-n (:- (simd-q8-prepack-bytes B H) :fixnum))
             (spine (make-protected-spine-mask '(0 1 15)))
             (extbl (make-exfold-table '((0 9 2 10000 80))))
             (reg   (make-delta-stratum-registry 20000 #t))
             (d-rec (make-delta-stratum 'qrec-gov 'quant-recovery 4 H H
                      scale-bps: 10000 scale-f32: 1.0 alpha: 4.0 norm-bps: 400
                      domain-tag: 42 layer: 0 target-module: 'o_proj dtype: 'bf16
                      a-f32: (%synth-f32 (* 4 H) 373 0.02)
                      b-f32: (%synth-f32 (* H 4) 379 0.02)))
             ;; Single governor starts ONLY with FP32 slab — NO pre-allocated FP16/INT8!
             (gov   (make-emmu-slab-demotion-governor nkv nb bt hd a-k32 a-v32
                      n-sink: 2 n-local: 2
                      k-min-u16: kmin k-max-u16: kmax
                      blk-dom-u32: bdom blk-seq-u32: bseq
                      cold-blocks: '(5))))
        (let lp ((i 0)) (when (fx< i C) (u32vector-set! v-cnd i (fx* i 23)) (lp (fx+ i 1))))
        (.call reg .hot-load! d-rec)
        (let ((run-wave
                (lambda (press ep s-buf alive-fn)
                  (let* ((a-out (make-f32vector (* B H) 0.0))
                         (cfg (hash ("slab_pool" pool) ("domain_tag" 42)
                                    ("kv_backend_select?" #t) ("host_pressure" press)
                                    ("kv_slab_governor" gov) ("wave_epoch" ep)
                                    ("gdn_plan" (compile-gdn-chunk-wave-plan nh T dk dv #t 4))
                                    ("gdn_s" s-buf) ("gdn_q" g-q) ("gdn_k" g-k) ("gdn_v" g-v)
                                    ("gdn_alpha" g-a) ("gdn_beta" g-b)
                                    ("gdn_delta" (make-f32vector (* nh T dv) 0.0))
                                    ("gdn_out"   (make-f32vector (* nh T dv) 0.0))
                                    ("proposed_commit_len" 2)
                                    ("attn_plan" (compile-emmu-batched-super32-plan B nq nkv nb nk bt hd 42 a-rd 4))
                                    ("attn_fp16_plan" (compile-emmu-fp16-kv-2d-plan B nq nkv nb bt hd 42 a-rd 2 2 0.4 4))
                                    ("attn_int8_plan" (compile-emmu-int8-i8mm-kv-2d-plan B nq nkv nb bt hd 42 a-rd 2 2 0.4 4))
                                    ("attn_q" a-q)
                                    ("attn_kept_out" (make-u32vector (fxarithmetic-shift-right nq 1) 0))
                                    ("attn_rdoms" a-rd) ("attn_kept" a-kp) ("attn_vis" a-vis)
                                    ("attn_out" a-out)
                                    ("moe_probes" '((0 5 9 4000)))
                                    ("ffn_plan" (compile-fused-ffn-wave-plan 'swiglu B M-ffn H 4))
                                    ("ffn_x" f-x) ("ffn_wq4k" f-w) ("ffn_out" (make-f32vector (* B M-ffn) 0.0))
                                    ("ffn_mode" mode)
                                    ("vocab_plan" (compile-vocab-wave-plan B V H 8 C 3.0 4))
                                    ("vocab_x" v-x) ("vocab_wn" v-wn) ("vocab_eps" 1.0e-6)
                                    ("vocab_prepack" (make-u8vector pre-n 0))
                                    ("vocab_wq6k" v-w) ("vocab_cands" v-cnd) ("vocab_out" (make-f32vector (* B C) 0.0))
                                    ("vocab_mode" -1)))
                         (res (with-oopp-effect-policy
                                (list (make-sse-disconnect-abort-handler alive-fn)
                                      (make-pressure-adaptive-kv-backend-handler
                                        recovery-delta-ids-fp16: '(qrec-gov)
                                        recovery-delta-ids-int8: '(qrec-gov))
                                      (make-delta-strata-resolver-handler reg)
                                      (make-exfold-cold-expert-handler spine '(2) extbl)
                                      (make-epistemic-attention-telemetry-handler (make-atomic-box #f))
                                      (make-epistemic-vocab-entropy-handler 'allow)
                                      (make-gdn-commit-policy-handler #f))
                                (lambda () (execute-unified-hybrid-oopp-wave/sse-guarded! cfg)))))
                    (values res a-out)))))
          ;; Step A: pressure=0 -> FP32, no quant-recovery, 1 slab
          (let-values (((r0 o0) (run-wave 0 1 (%f32-copy g-s0) (lambda (_) #t))))
            (let ((tr (hash-get r0 "trace")))
              (check (hash-get tr "attn_backend") => 'fp32-batched-super32)
              (check (hash-get tr "demotion_status") => 'already-at-tier)
              (check (hash-get tr "quant_recovery_applied") => #f)
              (check (%f32-all-finite? o0) => #t)))
          ;; Step B: pressure=1 -> lazily demotes FP32 -> FP16 + co-dispatches quant-recovery!
          (let-values (((r1 o1) (run-wave 1 2 (%f32-copy g-s0) (lambda (_) #t))))
            (let ((tr (hash-get r1 "trace")))
              (check (hash-get tr "attn_backend") => 'fp16-kv-2d-super32)
              (check (hash-get tr "demotion_status") => 'demoted-fp32-to-fp16)
              (check (hash-get tr "quant_recovery_applied") => #t)
              (check (hash-get tr "retired_slabs") => 1)
              (check (%f32-all-finite? o1) => #t)))
          (.call gov .reclaim-retired! 3)
          ;; Step C: pressure=2 -> lazily demotes FP16 -> Q8_0 INT8 I8MM via C11!
          (let-values (((r2 o2) (run-wave 2 4 (%f32-copy g-s0) (lambda (_) #t))))
            (let ((tr (hash-get r2 "trace")))
              (check (hash-get tr "attn_backend") => 'int8-i8mm-kv-2d-super32)
              (check (hash-get tr "demotion_status") => 'demoted-fp16-to-int8)
              (check (hash-get tr "quant_recovery_applied") => #t)
              (check (%f32-all-finite? o2) => #t)
              ;; Step D: pressure drops back to 0 -> stays safely on INT8 AND KEEPS quant-recovery!
              (.call gov .reclaim-retired! 5)
              (let-values (((r3 o3) (run-wave 0 6 (%f32-copy g-s0) (lambda (_) #t))))
                (let ((tr3 (hash-get r3 "trace")))
                  (check (hash-get tr3 "attn_backend") => 'int8-i8mm-kv-2d-super32)
                  (check (hash-get tr3 "demotion_status") => 'already-at-tier)
                  (check (hash-get tr3 "quant_recovery_applied") => #t)
                  (check (hash-get tr3 "retired_slabs") => 0)
                  (check (< (%f32-max-abs-diff o2 o3) 1.0e-6) => #t)))))
          ;; Step E: SSE disconnect after Stage 2 skips 3 stages & keeps GDN S_0 0-ULP untouched!
          (let ((s-ab (%f32-copy g-s0)))
            (let-values (((rab _) (run-wave 2 7 s-ab (lambda (k) (< k 2)))))
              (check (hash-get rab "status") => 'aborted-sse-disconnect)
              (check (hash-get rab "stages_skipped") => 3)
              (check (hash-get rab "committed_len") => 0)
              (check (%f32-exact-eq? s-ab g-s0) => #t))))))

    (test-case "4. Policy-bound timeline rewind: noisy-neighbor isolation, 1-ULP weight-drift 409 & counterfactual branch"
      (let* ((tmp (%make-tmp-dir "kont-p63-peft"))
             (d-v1 (path-expand "legal-v1" tmp))
             (d-v2 (path-expand "legal-v2" tmp))
             (d-1u (path-expand "legal-v1-1ulp" tmp))
             (d-tb (path-expand "tenant-b" tmp))
             (r 2) (din 16) (dout 16)
             (a1 (%synth-f32 (* r din) 401 0.05))
             (b1 (%synth-f32 (* dout r) 409 0.05))
             (a2 (%synth-f32 (* r din) 419 0.05))
             (b2 (%synth-f32 (* dout r) 421 0.05))
             (a1u (%f32-copy a1))
             (cp (make-delta-strata-control-plane 20000 #t))
             (tl (make-policy-bound-timeline)))
        ;; Flip EXACTLY 1 LSB (1 ULP!) of a single weight in `a1u` -> same shape & norm_bps!
        (f32vector-set! a1u 0 (f32-bits->flonum (+ (flonum->f32-bits (f32vector-ref a1 0)) 1)))
        (unwind-protect
          (begin
            (create-directory* tmp)
            (%write-tiny-peft! d-v1 r din dout a1 b1)
            (%write-tiny-peft! d-v2 r din dout a2 b2)
            (%write-tiny-peft! d-1u r din dout a1u b1)
            (%write-tiny-peft! d-tb r din dout a2 b1)
            (let-values (((ok _r _s) (.call cp .load-package! d-v1 'legal 10))) (check ok => #t))
            ;; Record Turns 1 & 2 for Tenant 10 binding to IDWR cut seal #x123456
            (let-values (((ok1 c1 e1) (.call tl .record-turn! "sess-a" 1001 "qwen4:legal" 10 cp
                                             kv-tier: 'fp32 idwr-cut-seal: 1193046)))
              (check ok1 => #t) (check c1 => 200) (check (hash-get e1 "turn_idx") => 1))
            (let-values (((ok2 _r _s) (.call tl .record-turn! "sess-a" 2048 "qwen4:legal" 10 cp
                                           kv-tier: 'fp32 idwr-cut-seal: 2236962)))
              (check ok2 => #t))
            ;; Noisy-neighbor Tenant 20 loads unrelated bundle -> bumps global epoch, ZERO drift for Tenant 10!
            (let-values (((okb _r _s) (.call cp .load-package! d-tb 'med 20))) (check okb => #t))
            ;; Cross-tenant rewind attempt fails closed with 403!
            (let-values (((okx cx rx) (.call tl .rewind! "sess-a" 1 20 cp)))
              (check okx => #f) (check cx => 403) (check rx => 'cross-tenant-rewind-denied))
            ;; Exact rewind for Tenant 10 succeeds despite Tenant 20 epoch bump!
            (let-values (((okr cr rr) (.call tl .rewind! "sess-a" 1 10 cp)))
              (check okr => #t) (check cr => 200)
              (check (hash-get rr "admission") => "exact-policy-rewind")
              (check (hash-get rr "cursor_tok") => 1001)
              (check (hash-get rr "idwr_cut_seal") => 1193046))
            ;; Record Turn 2 again, then hot-swap SAME bundle_id `'legal` with 1-ULP perturbed weight!
            (.call tl .record-turn! "sess-a" 3003 "qwen4:legal" 10 cp kv-tier: 'fp32)
            (let-values (((oks _r _s) (.call cp .swap-package! 'legal d-1u 'legal 10)))
              (check oks => #t))
            ;; Default rewind MUST FAIL CLOSED with 409 policy-drift-rejected on 1-ULP weight drift!
            (let-values (((okd cd rd) (.call tl .rewind! "sess-a" 1 10 cp)))
              (check okd => #f) (check cd => 409)
              (check (hash-get rd "error") => "policy-drift-rejected")
              (check (not (equal? (hash-get rd "expected_policy_seal")
                                  (hash-get rd "live_policy_seal"))) => #t)
              ;; History stays untouched (still 2 turns) after fail-closed rejection!
              (check (length (.call tl .session-history "sess-a")) => 2))
            ;; Swapping original exact `legal-v1` weights back restores exact rewind!
            (let-values (((okrb _r _s) (.call cp .swap-package! 'legal d-v1 'legal 10)))
              (check okrb => #t))
            (let-values (((oke ce re) (.call tl .rewind! "sess-a" 1 10 cp)))
              (check oke => #t) (check ce => 200)
              (check (hash-get re "admission") => "exact-policy-rewind"))
            ;; Swap to `legal-v2` and authorize explicit counterfactual policy branch!
            (.call tl .record-turn! "sess-a" 4004 "qwen4:legal" 10 cp kv-tier: 'fp32)
            (let-values (((oksw _r _s) (.call cp .swap-package! 'legal d-v2 'legal-v2 10)))
              (check oksw => #t))
            (let-values (((okm cm _) (.call tl .rewind! "sess-a" 1 10 cp)))
              (check okm => #f) (check cm => 409))
            (let-values (((okcf ccf rcf) (.call tl .rewind! "sess-a" 1 10 cp
                                                target-model-spec: "qwen4:legal-v2"
                                                target-kv-tier: 'int8
                                                allow-cross-policy?: #t)))
              (check okcf => #t) (check ccf => 200)
              (check (hash-get rcf "admission") => "counterfactual-policy-branch")
              (check (hash-get rcf "cursor_tok") => 1001)
              (check (length (hash-get (.call tl .summary) "branch_edges")) => 1)))
          (begin
            (%rm-rf-dir d-v1) (%rm-rf-dir d-v2) (%rm-rf-dir d-1u) (%rm-rf-dir d-tb)
            (%rm-rf-dir tmp)))))

    (test-case "5. Double-sealed atomic timeline persistence + 1-byte tamper 422 fail-closed"
      (let* ((tmp  (%make-tmp-dir "kont-p63-tl"))
             (snap (path-expand "timeline.json" tmp))
             (cp   (make-delta-strata-control-plane 10000 #t))
             (tl1  (make-policy-bound-timeline))
             (tl2  (make-policy-bound-timeline)))
        (unwind-protect
          (begin
            (create-directory* tmp)
            (.call tl1 .record-turn! "alpha" 10985 "gemma4" 7 cp kv-tier: 'fp16 idwr-cut-seal: 777)
            (.call tl1 .record-turn! "alpha" 11020 "gemma4" 7 cp kv-tier: 'int8 idwr-cut-seal: 888)
            (.call tl1 .rewind! "alpha" 1 7 cp target-model-spec: "qwen4" allow-cross-policy?: #t)
            (let-values (((oks cs rs) (.call tl1 .save-disk! snap)))
              (check oks => #t) (check cs => 200)
              (check (hash-get rs "branch_edges") => 1)
              ;; Atomic rename must leave no `.tmp` artifact behind!
              (check (file-exists? (string-append snap ".tmp")) => #f))
            (let-values (((okl cl rl) (.call tl2 .load-disk! snap)))
              (check okl => #t) (check cl => 200)
              (check (hash-get rl "session_count") => 1)
              (let ((h (car (.call tl2 .session-history "alpha"))))
                (check (hash-get h "cursor_tok") => 10985)
                (check (hash-get h "idwr_cut_seal") => 777)))
            ;; Flip 1 byte in cursor_tok ("10985" -> "10986") -> 422 fail-closed, live tl2 untouched!
            (let* ((raw (read-file-string snap))
                   (idx (let lp ((i 0) (n (string-length raw)))
                          (cond ((fx> (fx+ i 5) n) #f)
                                ((equal? (substring raw i (fx+ i 5)) "10985") i)
                                (else (lp (fx+ i 1) n)))))
                   (bad (string-append (substring raw 0 (+ idx 4)) "6"
                                       (substring raw (+ idx 5) (string-length raw)))))
              (call-with-output-file snap (lambda (p) (display bad p)))
              (let-values (((okt ct rt) (.call tl2 .load-disk! snap)))
                (check okt => #f) (check ct => 422) (check rt => 'tampered-timeline-snapshot)
                (check (hash-get (car (.call tl2 .session-history "alpha")) "cursor_tok") => 10985))))
          (%rm-rf-dir tmp))))

    (test-case "6. Live TCP loopback HTTP 408 slowloris defense + extra-router /v1/timelines/*"
      (let* ((cp  (make-delta-strata-control-plane 10000 #t))
             (tl  (make-policy-bound-timeline))
             (srv (start-delta-strata-loopback-server!
                    cp 0
                    read-timeout-sec: 0.12
                    extra-router: (lambda (m p b) (dispatch-policy-timeline-route tl cp m p b))))
             (port (vector-ref srv 1)))
        (unwind-protect
          (begin
            ;; (a) Idle client sending 0 bytes -> HTTP 408 Request Timeout
            (let ((c1 (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
              (unwind-protect
                (let-values (((code body) (%read-http-resp c1)))
                  (check code => 408)
                  (check (hash-get (%jdec body) "error") => "request-timeout"))
                (with-catch void (lambda () (close-port c1)))))
            ;; (b) Partial header without CRLFCRLF -> HTTP 408 Request Timeout
            (let ((c2 (open-tcp-client (list server-address: "127.0.0.1" port-number: port)))
                  (part (string->bytes "POST /v1/adapters/resolve HTTP/1.1\r\nHost: 127.0.0.1\r\n")))
              (unwind-protect
                (begin
                  (write-subu8vector part 0 (u8vector-length part) c2)
                  (force-output c2)
                  (let-values (((code body) (%read-http-resp c2)))
                    (check code => 408)
                    (check (hash-get (%jdec body) "error") => "request-timeout")))
                (with-catch void (lambda () (close-port c2)))))
            ;; (c) Complete header claiming Content-Length: 100, stalling after 5 bytes -> HTTP 408
            (let ((c3 (open-tcp-client (list server-address: "127.0.0.1" port-number: port)))
                  (part (string->bytes
                          "POST /v1/timelines/record HTTP/1.1\r\nContent-Length: 100\r\n\r\n{\"a\":")))
              (unwind-protect
                (begin
                  (write-subu8vector part 0 (u8vector-length part) c3)
                  (force-output c3)
                  (let-values (((code body) (%read-http-resp c3)))
                    (check code => 408)
                    (check (hash-get (%jdec body) "error") => "request-timeout")))
                (with-catch void (lambda () (close-port c3)))))
            ;; (d) Healthy `/v1/timelines/record` + `GET /v1/timelines` succeeds with HTTP 200!
            (let-values (((c-rec j-rec)
                          (%http-json port "POST" "/v1/timelines/record"
                            (hash ("session_id" "live-1") ("cursor_tok" 512)
                                  ("model" "qwen4") ("domain_tag" 10) ("kv_tier" "fp16")))))
              (check c-rec => 200)
              (check (hash-get j-rec "turn_idx") => 1))
            (let-values (((c-ls j-ls) (%http-json port "GET" "/v1/timelines" #f)))
              (check c-ls => 200)
              (check (hash-get j-ls "session_count") => 1)))
          (stop-delta-strata-loopback-server! srv))))))
