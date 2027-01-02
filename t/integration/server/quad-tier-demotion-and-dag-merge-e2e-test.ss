;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 64 End-to-End Integration Suite (`quad-tier-demotion-and-dag-merge-e2e-test.ss`):
;;;   1. 4-tier monotone EMMU Plane-B demotion (`FP32 -> FP16 -> Q8_0 INT8 -> ADR-0103
;;;      Dual-Tier Q8_0 Hot + Split-8 Q4_0 Warm`) using real C11 Seqlock `+4` migration
;;;      (`ADR-0104`), live per-block `Q4_WARM -> Q8_HOT -> Q4_WARM` migration, honest
;;;      logical vs dense backing accounting, and fail-closed upward promotion denial.
;;;   2. Standalone `'mixed-q4` demotion without Plane-A `blk_dom`/`blk_seq` (1-block
;;;      `O(bt*hd)` scratch -> real C11 `quantize-emmu-q4-kv-slab!`) + direct `fp32 -> mixed-q4`.
;;;   3. Live 5-stage SSE-guarded hybrid OOPP wave driven across ALL 4 real C11 backends
;;;      (`pressure = 0, 1, 2, 3`) via `'emmu/select-kv-tier` + persistent
;;;      `quant-recovery` LoRA when pressure drops back to `0` from `'mixed-q4`.
;;;   4. `O(1)` cached bundle weight fingerprint (hashed ONCE per load/swap across 50
;;;      policy queries) + non-destructive DAG `.fork-branch!` + dual-parent `.merge-branches!`:
;;;      exact C4 diamond dedup (`a+b` U `b+c` -> `a+b+c`), `409 diamond-policy-conflict`
;;;      on 1-ULP same-id weight conflict, `409 merged-norm-cap-exceeded`, `403` cross-tenant,
;;;      and double-sealed persistence tamper `422`.
;;;   5. Live TCP loopback HTTP `503 Service Unavailable` concurrency cap (`max-conns: 1`)
;;;      + real TCP FIN half-close `400 truncated-body` + `/v1/timelines/{fork,merge}` HTTP routes.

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
        :tao3k/kontinuum/runtime/emmu-kv/mixed-kv-tier-executor
        :tao3k/kontinuum/std/lease/moe-exfold-tripath
        :tao3k/kontinuum/runtime/residency/quantized-delta-strata
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/runtime/residency/emmu-slab-demotion-governor
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/hybrid-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/rest
        :tao3k/kontinuum/runtime/residency/features/delta-strata-control/control-plane
        :tao3k/kontinuum/runtime/residency/features/oopp-wave-sync/wave-sync
        :tao3k/kontinuum/runtime/residency/features/policy-timeline/timeline
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/timeline-binding
        :std/sync/atomic)

(export quad-tier-demotion-and-dag-merge-e2e-test)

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
  (let* ((nb (fxquotient K 256)) (v (make-u8vector (* M nb 144) 0)))
    (let lp ((i 0) (st seed))
      (when (fx< i (u8vector-length v))
        (let ((nx (modulo (+ (* st 1103515245) 12345) 2147483648)))
          (u8vector-set! v i (fxand nx #x3F))
          (lp (fx+ i 1) nx))))
    v))

(def (%synth-q6k V K seed)
  (let* ((nb (fxquotient K 256)) (v (make-u8vector (* V nb 210) 0)))
    (let lp ((i 0) (st seed))
      (when (fx< i (u8vector-length v))
        (let ((nx (modulo (+ (* st 1103515245) 12345) 2147483648)))
          (u8vector-set! v i (fxand nx #x3F))
          (lp (fx+ i 1) nx))))
    v))

(def (%f32-copy src)
  (let* ((n (f32vector-length src)) (dst (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n) (f32vector-set! dst i (f32vector-ref src i)) (lp (fx+ i 1))))
    dst))

(def (%f32-all-finite? v)
  (let ((n (f32vector-length v)))
    (let lp ((i 0))
      (cond ((fx>= i n) #t)
            ((or (flnan? (f32vector-ref v i)) (flinfinite? (f32vector-ref v i))) #f)
            (else (lp (fx+ i 1)))))))

(def (%make-tmp-dir (prefix : :string))
  (path-expand (string-append prefix "-" (number->string (getpid)))
               (or (getenv "TMPDIR" #f) "/tmp")))

(def (%rm-rf-dir dir)
  (when (file-exists? dir)
    (for-each (lambda (name)
                (with-catch void (lambda () (delete-file (path-expand name dir)))))
              (with-catch (lambda (_) '()) (lambda () (directory-files dir))))
    (with-catch void (lambda () (delete-directory dir)))))

(def (%write-peft! dir rank d-in d-out a-vec b-vec)
  (write-peft-adapter-package!
    dir
    (list (hash ("prefix" "base_model.model.model.layers.0.self_attn.o_proj")
                ("dtype" "F32") ("rank" rank) ("d_in" d-in) ("d_out" d-out)
                ("a_f32" a-vec) ("b_f32" b-vec)))
    default-rank: rank default-alpha: (exact->inexact rank)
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
                    (cond ((fx> (fx+ i 4) total) #f)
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
                 (string-append method " " path " HTTP/1.1\r\nHost: 127.0.0.1\r\n"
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

(def quad-tier-demotion-and-dag-merge-e2e-test
  (test-suite "Phase 64: 4-Tier Mixed-Q4 Demotion, C4 DAG Merge & REST 503/O(1) Fingerprint"

    (test-case "1. 4-tier ladder (FP32 -> FP16 -> INT8 -> mixed-q4) via real C11 Seqlock + live block migrate"
      (let* ((nkv 2) (nb 16) (bt 16) (hd 32)
             (per-side (* nkv nb bt hd))
             (elems-kv (* 2 per-side))
             (kf (%synth-f32 per-side 601 0.4))
             (vf (%synth-f32 per-side 607 0.3))
             (bdom (make-u32vector (* nkv nb) 42))
             (bseq (make-u32vector (* nkv nb) 4))
             (gov (make-emmu-slab-demotion-governor nkv nb bt hd kf vf
                    n-sink: 2 n-local: 2 blk-dom-u32: bdom blk-seq-u32: bseq)))
        (check (slab-tier-half-bytes-per-elem 'fp32) => 8)
        (check (slab-tier-half-bytes-per-elem 'fp16) => 4)
        (check (slab-tier-half-bytes-per-elem 'int8) => 2)
        (check (slab-tier-half-bytes-per-elem 'mixed-q4) => 1)
        (let-values (((o1 _r1 s1) (.call gov .demote-to! 'fp16 1)))
          (check o1 => #t)
          (check (hash-get s1 "active_payload_bytes") => (* elems-kv 2)))
        (.call gov .reclaim-retired! 2)
        (let-values (((o2 _r2 s2) (.call gov .demote-to! 'int8 3)))
          (check o2 => #t)
          (check (hash-get s2 "active_payload_bytes") => elems-kv))
        (.call gov .reclaim-retired! 4)
        ;; Demote INT8 -> mixed-q4 using REAL C11 Seqlock `migrate-emmu-block-tier!` (`0` scratch!)
        (let-values (((o3 r3 s3) (.call gov .demote-to! 'mixed-q4 5)))
          (check o3 => #t)
          (check r3 => 'demoted-int8-to-mixed-q4)
          (check (hash-get s3 "active_tier") => 'mixed-q4)
          (check (hash-get s3 "hot_blocks") => 8)     ;; 2 kv * (2 sink + 2 local)
          (check (hash-get s3 "warm_blocks") => 24)   ;; 2 kv * 12 interior
          (check (hash-get s3 "last_scratch_bytes") => 0)
          (check (hash-get s3 "seqlock_migrations_total") => 24)
          ;; Logical payload strictly < INT8 (`(8*1 + 24*0.5)/32 = 20/32 = 62.5%` of Q8_0!)
          (check (< (hash-get s3 "active_payload_bytes") elems-kv) => #t)
          ;; Honest dense backing >= logical payload, AND strictly < FP32!
          (check (>= (hash-get s3 "backing_buffer_bytes") (hash-get s3 "active_payload_bytes")) => #t)
          (check (< (hash-get s3 "backing_buffer_bytes") (hash-get s3 "fp32_bytes")) => #t)
          ;; Anchor sink blk=0 untouched (`seq=4`), interior blk=5 bumped by `+4` (`seq=8`)!
          (check (u32vector-ref bseq 0) => 4)
          (check (u32vector-ref bseq 5) => 8))
        ;; Live ADR-0104 C11 Seqlock promote interior blk=5 back to Q8_HOT (`seq: 8 -> 12`)
        (let-values (((om rm sm) (.call gov .migrate-block-tier! 0 5 42 +emmu-kv-tier-q8-hot+)))
          (check om => #t) (check rm => 'migrated)
          (check (hash-get sm "hot_blocks") => 9)
          (check (hash-get sm "warm_blocks") => 23)
          (check (u32vector-ref bseq 5) => 12))
        ;; Sink blk=0 cannot offload to Q4_WARM (RT-1 fail-closed!)
        (let-values (((obad rbad _s) (.call gov .migrate-block-tier! 0 0 42 +emmu-kv-tier-q4-warm+)))
          (check obad => #f) (check rbad => 'seqlock-migration-rejected))
        ;; Upward slab promotion from `mixed-q4` strictly denied!
        (let-values (((u1 ru1 _s1) (.call gov .demote-to! 'int8 6)))
          (check u1 => #f) (check ru1 => 'irreversible-lossy-promotion-denied))
        (let-values (((u2 ru2 _s2) (.call gov .demote-to! 'fp32 6)))
          (check u2 => #f) (check ru2 => 'irreversible-lossy-promotion-denied))
        (check (.call gov .reachable-backends) => '(mixed-q8-q4-kv-2d-super32))))

    (test-case "2. Standalone mixed-q4 demotion (no blk_dom/seq, 1-block scratch) & direct fp32 -> mixed-q4"
      (let* ((nkv 2) (nb 8) (bt 16) (hd 32)
             (per-side (* nkv nb bt hd))
             (elems-kv (* 2 per-side))
             (kf (%synth-f32 per-side 613 0.3))
             (vf (%synth-f32 per-side 617 0.3))
             (gov (make-emmu-slab-demotion-governor nkv nb bt hd kf vf n-sink: 1 n-local: 1)))
        (let-values (((ok rsn sn) (.call gov .demote-to! 'mixed-q4 1)))
          (check ok => #t)
          (check rsn => 'demoted-fp32-to-mixed-q4)
          (check (hash-get sn "hot_blocks") => 4)
          (check (hash-get sn "warm_blocks") => 12)
          (check (< (hash-get sn "last_scratch_bytes") (* per-side 4)) => #t)
          (check (< (hash-get sn "active_payload_bytes") elems-kv) => #t)
          ;; Full old FP32 slab retired to QSBR!
          (check (hash-get sn "retired_bytes") => (* elems-kv 4)))
        (let ((dr (.call gov .reclaim-retired! 2)))
          (check (hash-get dr "reclaimed_slabs") => 1)
          (check (hash-get dr "retired_bytes") => 0))))

    (test-case "3. Live 5-stage SSE-guarded hybrid OOPP wave across ALL 4 real C11 backends (p=0,1,2,3 -> 0)"
      (let* ((pool (create-worker-slab-pool 9))
             (mode (if (substrate-has-i8mm?) +i8mm-mode-smmla+ +i8mm-mode-scalar+))
             (nh 8) (T 4) (dk 32) (dv 32)
             (g-s0 (%synth-f32 (* nh dk dv) 631 0.1))
             (g-q  (%synth-f32 (* nh T dk) 641 0.2))
             (g-k  (%synth-f32 (* nh T dk) 643 0.2))
             (g-v  (%synth-f32 (* nh T dv) 647 0.2))
             (g-a  (%synth-f32-range (* nh T) 653 0.75 0.92))
             (g-b  (%synth-f32-range (* nh T) 659 0.08 0.20))
             (B 4) (nq 8) (nkv 2) (nb 16) (nk 4) (bt 16) (hd 32) (H (* nq hd))
             (kv-sz (* nkv nb bt hd))
             (a-q   (make-f32vector (* B H) 0.2))
             (a-k32 (%synth-f32 kv-sz 661 0.25))
             (a-v32 (%synth-f32 kv-sz 673 0.20))
             (kmin  (make-u16vector (* nkv nb hd) (flonum->f16-bits -0.05)))
             (kmax  (make-u16vector (* nkv nb hd) (flonum->f16-bits 0.05)))
             (bdom  (make-u32vector (* nkv nb) 42))
             (bseq  (make-u32vector (* nkv nb) 4))
             (btier0 (make-emmu-mixed-kv-tier-table nkv nb 2 2))
             (a-rd  (make-u32vector B 42))
             (a-kp  (u32vector 0 1 14 15))
             (a-vis (make-u8vector (* B nk) 1))
             (M-ffn 64) (V 512) (C 16)
             (f-x   (%synth-f32 (* B H) 677 0.3))
             (f-w   (%synth-q4k M-ffn H 683))
             (v-x   (%synth-f32 (* B H) 691 0.5))
             (v-wn  (%synth-f32 H 701 0.8))
             (v-w   (%synth-q6k V H 709))
             (v-cnd (make-u32vector C 0))
             (pre-n (:- (simd-q8-prepack-bytes B H) :fixnum))
             (spine (make-protected-spine-mask '(0 1 15)))
             (extbl (make-exfold-table '((0 9 2 10000 80))))
             (reg   (make-delta-stratum-registry 20000 #t))
             (d-q4  (make-delta-stratum 'qrec-q4 'quant-recovery 4 H H
                      scale-bps: 10000 scale-f32: 1.0 alpha: 4.0 norm-bps: 400
                      domain-tag: 42 layer: 0 target-module: 'o_proj dtype: 'bf16
                      a-f32: (%synth-f32 (* 4 H) 719 0.02)
                      b-f32: (%synth-f32 (* H 4) 727 0.02)))
             (gov   (make-emmu-slab-demotion-governor nkv nb bt hd a-k32 a-v32
                      n-sink: 2 n-local: 2
                      k-min-u16: kmin k-max-u16: kmax
                      blk-dom-u32: bdom blk-seq-u32: bseq)))
        (let lp ((i 0)) (when (fx< i C) (u32vector-set! v-cnd i (fx* i 23)) (lp (fx+ i 1))))
        (.call reg .hot-load! d-q4)
        (let ((run-w
                (lambda (press ep)
                  (let* ((a-out (make-f32vector (* B H) 0.0))
                         (cfg (hash ("slab_pool" pool) ("domain_tag" 42)
                                    ("kv_backend_select?" #t) ("host_pressure" press)
                                    ("kv_slab_governor" gov) ("wave_epoch" ep)
                                    ("gdn_plan" (compile-gdn-chunk-wave-plan nh T dk dv #t 4))
                                    ("gdn_s" (%f32-copy g-s0)) ("gdn_q" g-q) ("gdn_k" g-k) ("gdn_v" g-v)
                                    ("gdn_alpha" g-a) ("gdn_beta" g-b)
                                    ("gdn_delta" (make-f32vector (* nh T dv) 0.0))
                                    ("gdn_out"   (make-f32vector (* nh T dv) 0.0))
                                    ("proposed_commit_len" 2)
                                    ("attn_plan" (compile-emmu-batched-super32-plan B nq nkv nb nk bt hd 42 a-rd 4))
                                    ("attn_fp16_plan" (compile-emmu-fp16-kv-2d-plan B nq nkv nb bt hd 42 a-rd 2 2 0.4 4))
                                    ("attn_int8_plan" (compile-emmu-int8-i8mm-kv-2d-plan B nq nkv nb bt hd 42 a-rd 2 2 0.4 4))
                                    ("attn_mixed_q4_plan" (compile-emmu-mixed-kv-2d-plan B nq nkv nb bt hd 42 a-rd btier0 2 2 0.4 4))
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
                                (list (make-sse-disconnect-abort-handler (lambda (_) #t))
                                      (make-pressure-adaptive-kv-backend-handler
                                        recovery-delta-ids-fp16: '(qrec-q4)
                                        recovery-delta-ids-int8: '(qrec-q4)
                                        recovery-delta-ids-mixed-q4: '(qrec-q4))
                                      (make-delta-strata-resolver-handler reg)
                                      (make-exfold-cold-expert-handler spine '(2) extbl)
                                      (make-epistemic-attention-telemetry-handler (make-atomic-box #f))
                                      (make-epistemic-vocab-entropy-handler 'allow)
                                      (make-gdn-commit-policy-handler #f))
                                (lambda () (execute-unified-hybrid-oopp-wave/sse-guarded! cfg)))))
                    (values (hash-get res "trace") a-out)))))
          (let-values (((t0 o0) (run-w 0 1)))
            (check (hash-get t0 "attn_backend") => 'fp32-batched-super32)
            (check (hash-get t0 "quant_recovery_applied") => #f)
            (check (%f32-all-finite? o0) => #t))
          (let-values (((t1 o1) (run-w 1 2)))
            (check (hash-get t1 "attn_backend") => 'fp16-kv-2d-super32)
            (check (hash-get t1 "quant_recovery_applied") => #t)
            (check (%f32-all-finite? o1) => #t))
          (.call gov .reclaim-retired! 3)
          (let-values (((t2 o2) (run-w 2 4)))
            (check (hash-get t2 "attn_backend") => 'int8-i8mm-kv-2d-super32)
            (check (hash-get t2 "quant_recovery_applied") => #t)
            (check (%f32-all-finite? o2) => #t))
          (.call gov .reclaim-retired! 5)
          ;; Pressure = 3 -> lazily demotes to ADR-0103 dual-tier Q8 hot + Split-8 Q4 warm!
          (let-values (((t3 o3) (run-w 3 6)))
            (check (hash-get t3 "attn_backend") => 'mixed-q8-q4-kv-2d-super32)
            (check (hash-get t3 "demotion_status") => 'demoted-int8-to-mixed-q4)
            (check (hash-get t3 "quant_recovery_applied") => #t)
            (check (< (hash-get t3 "attn_kv_bytes") (* kv-sz 1)) => #t)
            (check (%f32-all-finite? o3) => #t))
          ;; Pressure recovers back to 0 -> stays on mixed-q4 AND retains quant-recovery LoRA!
          (let-values (((t4 o4) (run-w 0 7)))
            (check (hash-get t4 "attn_backend") => 'mixed-q8-q4-kv-2d-super32)
            (check (hash-get t4 "quant_recovery_applied") => #t)
            (check (%f32-all-finite? o4) => #t)))))

    (test-case "4. O(1) cached weight fingerprint + DAG fork + dual-parent C4 diamond merge & conflicts"
      (let* ((tmp  (%make-tmp-dir "kont-p64-dag"))
             (da   (path-expand "ad-a" tmp))
             (db   (path-expand "ad-b" tmp))
             (dc   (path-expand "ad-c" tmp))
             (db1u (path-expand "ad-b-1ulp" tmp))
             (snap (path-expand "dag.json" tmp))
             (r 2) (din 16) (dout 16)
             (aa (%synth-f32 (* r din) 733 0.08)) (ba (%synth-f32 (* dout r) 739 0.08))
             (ab (%synth-f32 (* r din) 743 0.08)) (bb (%synth-f32 (* dout r) 751 0.08))
             (ac (%synth-f32 (* r din) 757 0.08)) (bc (%synth-f32 (* dout r) 761 0.08))
             (ab1 (%f32-copy ab))
             (cp   (make-delta-strata-control-plane 20000 #t))
             (cp-sm (make-delta-strata-control-plane 1 #t)) ;; tiny norm cap to prove 409 overflow
             (tl   (make-policy-bound-timeline))
             (tl2  (make-policy-bound-timeline)))
        (f32vector-set! ab1 0 (f32-bits->flonum (+ (flonum->f32-bits (f32vector-ref ab 0)) 1)))
        (unwind-protect
          (begin
            (create-directory* tmp)
            (%write-peft! da r din dout aa ba)
            (%write-peft! db r din dout ab bb)
            (%write-peft! dc r din dout ac bc)
            (%write-peft! db1u r din dout ab1 bb)
            (.call cp .load-package! da 'a 10)
            (.call cp .load-package! db 'b 10)
            (.call cp .load-package! dc 'c 10)
            ;; Verify O(1) fingerprint cache: 3 computes at load, 0 extra across 20 queries!
            (let lp ((i 0))
              (when (fx< i 20)
                (.call cp .policy-fingerprint "qwen4:a+b" 10)
                (lp (fx+ i 1))))
            (let ((ts (.call cp .telemetry-snapshot)))
              (check (hash-get ts "fingerprint_hash_computes") => 3)
              (check (hash-get ts "fingerprint_cache_hits") => 40))
            ;; Shared Turn 1 trunk -> non-destructive fork `left` & `right`
            (.call tl .record-turn! "trunk" 100 "qwen4:b" 10 cp kv-tier: 'fp16)
            (let-values (((of1 cf1 _fe1) (.call tl .fork-branch! "trunk" 1 "left" 10)))
              (check of1 => #t) (check cf1 => 200))
            (let-values (((of2 cf2 _fe2) (.call tl .fork-branch! "trunk" 1 "right" 10)))
              (check of2 => #t) (check cf2 => 200))
            ;; Cross-tenant fork fails closed with 403!
            (let-values (((ofx cfx _fex) (.call tl .fork-branch! "trunk" 1 "evil" 99)))
              (check ofx => #f) (check cfx => 403))
            ;; Diverge: `left` uses `a+b`, `right` uses `b+c` (diamond on `b`!)
            (.call tl .record-turn! "left"  201 "qwen4:a+b" 10 cp kv-tier: 'int8)
            (.call tl .record-turn! "right" 309 "qwen4:b+c" 10 cp kv-tier: 'int8)
            ;; Exact dual-parent DAG merge deduplicates `b` (`dedup_count = 1`, `qwen4:a+b+c`, LCA = 1)!
            (let-values (((om cm mn) (.call tl .merge-branches! "main-merged" "left" "right" 10 cp
                                            winner-cursor: 309)))
              (check om => #t) (check cm => 200)
              (check (hash-get mn "admission") => "exact-dag-merge")
              (check (hash-get mn "lca_turn") => 1)
              (check (hash-get mn "dedup_count") => 1)
              (check (hash-get mn "merged_model_spec") => "qwen4:a+b+c")
              (check (hash-get mn "winner_cursor") => 309))
            ;; Norm cap overflow fails closed with 409!
            (let-values (((onc cnc rnc) (.call tl .merge-branches! "ovf" "left" "right" 10 cp-sm)))
              (check onc => #f) (check cnc => 409)
              (check (hash-get rnc "error") => "merged-norm-cap-exceeded"))
            ;; Double-sealed persistence preserves forks + merges; 1-byte tamper rejected with 422!
            (let-values (((os cs rs) (.call tl .save-disk! snap)))
              (check os => #t) (check cs => 200)
              (check (hash-get rs "fork_edges") => 2)
              (check (hash-get rs "merge_nodes") => 1))
            (let-values (((ol cl rl) (.call tl2 .load-disk! snap)))
              (check ol => #t) (check cl => 200)
              (check (hash-get rl "merge_nodes") => 1))
            (let* ((raw (read-file-string snap))
                   (idx (let lp ((i 0) (n (string-length raw)))
                          (cond ((fx> (fx+ i 11) n) #f)
                                ((equal? (substring raw i (fx+ i 11)) "qwen4:a+b+c") i)
                                (else (lp (fx+ i 1) n)))))
                   (bad (string-append (substring raw 0 (+ idx 10)) "d"
                                       (substring raw (+ idx 11) (string-length raw)))))
              (call-with-output-file snap (lambda (p) (display bad p)))
              (let-values (((ot ct rt) (.call tl2 .load-disk! snap)))
                (check ot => #f) (check ct => 422) (check rt => 'tampered-timeline-snapshot)))
            ;; Swap `b` in-place to 1-ULP-altered `db1u`, record turn on `right` -> diamond conflict 409!
            (.call cp .swap-package! 'b db1u 'b 10)
            (.call tl .record-turn! "right" 411 "qwen4:b+c" 10 cp kv-tier: 'int8)
            (let-values (((od cd rd) (.call tl .merge-branches! "boom" "left" "right" 10 cp
                                            allow-cross-policy?: #t)))
              ;; Even with `allow-cross-policy?: #t`, same-id digest conflict MUST reject 409!
              (check od => #f) (check cd => 409)
              (check (hash-get rd "error") => "diamond-policy-conflict")
              (check (hash-get rd "bundle_id") => "b")))
          (begin (%rm-rf-dir da) (%rm-rf-dir db) (%rm-rf-dir dc) (%rm-rf-dir db1u)
                 (%rm-rf-dir tmp)))))

    (test-case "5. Live TCP loopback 503 concurrency cap + TCP FIN 400 truncated-body + /v1/timelines/{fork,merge}"
      (let* ((cp  (make-delta-strata-control-plane 10000 #t))
             (tl  (make-policy-bound-timeline))
             (srv (start-delta-strata-loopback-server!
                    cp 0
                    read-timeout-sec: 0.35
                    max-conns: 1
                    extra-router: (lambda (m p b) (dispatch-policy-timeline-route tl cp m p b))))
             (port (vector-ref srv 1)))
        (unwind-protect
          (begin
            ;; (a) Occupy the single connection slot with a stalling client -> 2nd client gets 503!
            (let ((hold (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
              (unwind-protect
                (begin
                  (thread-sleep! 0.04)
                  (let-values (((c503 j503) (%http-json port "GET" "/v1/timelines" #f)))
                    (check c503 => 503)
                    (check (hash-get j503 "error") => "too-many-connections")))
                (with-catch void (lambda () (close-port hold)))))
            ;; Let server notice closed `hold` and release slot
            (thread-sleep! 0.06)
            ;; (b) Early TCP FIN half-close mid-body -> HTTP 400 `truncated-body` (not 408!)
            (let ((cfin (open-tcp-client (list server-address: "127.0.0.1" port-number: port)))
                  (part (string->bytes
                          "POST /v1/timelines/record HTTP/1.1\r\nContent-Length: 80\r\n\r\n{\"x\":1")))
              (unwind-protect
                (begin
                  (write-subu8vector part 0 (u8vector-length part) cfin)
                  (force-output cfin)
                  (close-output-port cfin)
                  (let-values (((c400 b400) (%read-http-resp cfin)))
                    (check c400 => 400)
                    (check (hash-get (%jdec b400) "error") => "truncated-body")))
                (with-catch void (lambda () (close-port cfin)))))
            ;; (c) HTTP `/v1/timelines/{record,fork,merge}` round-trip -> HTTP 200!
            (let-values (((cr _jr) (%http-json port "POST" "/v1/timelines/record"
                                     (hash ("session_id" "s0") ("cursor_tok" 11)
                                           ("model" "gemma4") ("domain_tag" 5)))))
              (check cr => 200))
            (let-values (((cf1 _jf1) (%http-json port "POST" "/v1/timelines/fork"
                                       (hash ("src_session" "s0") ("at_turn" 1)
                                             ("dst_session" "sL") ("domain_tag" 5)))))
              (check cf1 => 200))
            (let-values (((cf2 _jf2) (%http-json port "POST" "/v1/timelines/fork"
                                       (hash ("src_session" "s0") ("at_turn" 1)
                                             ("dst_session" "sR") ("domain_tag" 5)))))
              (check cf2 => 200))
            (let-values (((cm jm) (%http-json port "POST" "/v1/timelines/merge"
                                    (hash ("target_session" "sM") ("left_session" "sL")
                                          ("right_session" "sR") ("domain_tag" 5)))))
              (check cm => 200)
              (check (hash-get jm "admission") => "exact-dag-merge"))
            (let ((st (loopback-server-stats srv)))
              (check (hash-get st "max_conns") => 1)
              (check (<= (hash-get st "peak_conns") 1) => #t)
              (check (>= (hash-get st "rejected_503_total") 1) => #t)
              (check (>= (hash-get st "truncated_400_total") 1) => #t)))
          (stop-delta-strata-loopback-server! srv))))))
