;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 61 E2E Suite: Yuanxu `Server.scheduler-plane` +feature Contracts
;;; (`+delta-strata`, `+oopp-hybrid-wave`, `+sse-zero-rollback`), Live Loopback
;;; HTTP/1.1 PEFT REST Control Plane & Stage-Ordered SSE Disconnect Zero-Rollback
;;; GDN Delimited Abort (`C_METAL_CUDA_FILES_CHANGED=0`).

(import
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime :std/test
        :std/os/pid
        :std/encoding/json
        :std/misc/ports
        :clan/poo/object
        :tao3k/kontinuum/init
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
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/hybrid-wave
        :tao3k/kontinuum/runtime/residency/features/policy-timeline/timeline
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/rest
        :tao3k/kontinuum/runtime/residency/features/delta-strata-control/control-plane
        :tao3k/kontinuum/runtime/residency/features/oopp-wave-sync/wave-sync
        :std/sync/atomic)

(export delta-strata-rest-and-sse-abort-e2e-test)

(def %t-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%lcg (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* s 48271) 12345) #x3FFFFFFF))

(def (%synth-f32 (n : :fixnum) (seed : :fixnum) (scale : :flonum)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (s seed))
      (when (fx< i n)
        (let* ((s2 (%lcg s))
               (u  (fl- (fl/ (exact->inexact (fxand s2 1023)) 512.0) 1.0)))
          (f32vector-set! v i (fl* u scale))
          (lp (fx+ i 1) s2))))
    v))

(def (%synth-f32-range (n : :fixnum) (seed : :fixnum) (lo : :flonum) (hi : :flonum)) => :f32vector
  (let ((v (make-f32vector n 0.0))
        (span (fl- hi lo)))
    (let lp ((i 0) (s seed))
      (when (fx< i n)
        (let* ((s2 (%lcg s))
               (u  (fl/ (exact->inexact (fxand s2 1023)) 1023.0)))
          (f32vector-set! v i (fl+ lo (fl* u span)))
          (lp (fx+ i 1) s2))))
    v))

(def (%synth-q4k (M : :fixnum) (K : :fixnum) (seed : :fixnum)) => :u8vector
  (let* ((tot (fx* M (fxquotient K 256)))
         (w   (make-u8vector (fx* tot 144) 0)))
    (let lp ((sb 0) (s seed))
      (when (fx< sb tot)
        (let ((base (fx* sb 144)))
          (u8vector-set! w base #x00) (u8vector-set! w (fx+ base 1) #x2C)
          (u8vector-set! w (fx+ base 2) #x00) (u8vector-set! w (fx+ base 3) #x24)
          (let blp ((j 4) (sj s))
            (if (fx< j 144)
              (let ((sj2 (%lcg sj)))
                (u8vector-set! w (fx+ base j) (fxand (fxarithmetic-shift-right sj2 8) 255))
                (blp (fx+ j 1) sj2))
              (lp (fx+ sb 1) sj))))))
    w))

(def (%synth-q6k (M : :fixnum) (K : :fixnum) (seed : :fixnum)) => :u8vector
  (let* ((tot (fx* M (fxquotient K 256)))
         (w   (make-u8vector (fx* tot 210) 0)))
    (let lp ((sb 0) (s seed))
      (when (fx< sb tot)
        (let ((base (fx* sb 210)))
          (let blp ((j 0) (sj s))
            (if (fx< j 192)
              (let ((sj2 (%lcg sj)))
                (u8vector-set! w (fx+ base j) (fxand (fxarithmetic-shift-right sj2 8) 255))
                (blp (fx+ j 1) sj2))
              (let slp ((k 0) (sk sj))
                (if (fx< k 16)
                  (let* ((sk2 (%lcg sk))
                         (sv  (fx- (fxand (fxarithmetic-shift-right sk2 8) 31) 16)))
                    (u8vector-set! w (fx+ base (fx+ 192 k)) (fxand sv 255))
                    (slp (fx+ k 1) sk2))
                  (begin
                    (u8vector-set! w (fx+ base 208) #x00)
                    (u8vector-set! w (fx+ base 209) #x2C)
                    (lp (fx+ sb 1) sk)))))))))
    w))

(def (%f32-copy (src : :f32vector)) => :f32vector
  (let* ((n (f32vector-length src))
         (dst (make-f32vector n 0.0)))
    (subf32vector-move! src 0 n dst 0)
    dst))

(def (%f32-bit-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i n) #t)
                 ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%str-contains? (hay : :string) (ndl : :string)) => :boolean
  (let ((hn (string-length hay)) (nn (string-length ndl)))
    (let lp ((i 0))
      (cond ((> (+ i nn) hn) #f)
            ((equal? (substring hay i (+ i nn)) ndl) #t)
            (else (lp (fx+ i 1)))))))

(def (%rm-dir! (dir : :string))
  (when (file-exists? dir)
    (for-each (lambda (f)
                (let ((p (path-expand f dir)))
                  (when (file-exists? p) (delete-file p))))
              (directory-files dir))
    (delete-directory dir)))

;; Minimal raw HTTP/1.1 loopback TCP client over `127.0.0.1:<port>`.
(def (%http-req (port : :fixnum) (method : :string) (path : :string) (json-obj #f))
  (let* ((body (if json-obj
                 (let ((sp (open-output-string))) (write-json sp json-obj) (get-output-string sp))
                 ""))
         (blen (u8vector-length (string->bytes body)))
         (conn (open-tcp-client (list server-address: "127.0.0.1"
                                      port-number: port
                                      eol-encoding: 'lf))))
    (unwind-protect
      (begin
        (let* ((bb (string->bytes body))
               (hb (string->bytes
                     (string-append
                       method " " path " HTTP/1.1\r\n"
                       "Host: 127.0.0.1\r\n"
                       "Content-Type: application/json\r\n"
                       "Content-Length: " (number->string (u8vector-length bb)) "\r\n"
                       "Connection: close\r\n\r\n"))))
          (write-subu8vector hb 0 (u8vector-length hb) conn)
          (when (> (u8vector-length bb) 0)
            (write-subu8vector bb 0 (u8vector-length bb) conn))
          (force-output conn))
        (let* ((raw-all
                 (let ((chunks '()) (tot 0))
                   (let lp ()
                     (let* ((tmp (make-u8vector 4096 0))
                            (got (read-subu8vector tmp 0 4096 conn)))
                       (if (and (integer? got) (> got 0))
                         (begin
                           (set! chunks (cons (subu8vector tmp 0 got) chunks))
                           (set! tot (+ tot got))
                           (lp))
                         (let ((out (make-u8vector tot 0)))
                           (let copy ((cs (reverse chunks)) (off 0))
                             (if (null? cs)
                               out
                               (let ((c (car cs)))
                                 (subu8vector-move! c 0 (u8vector-length c) out off)
                                 (copy (cdr cs) (+ off (u8vector-length c))))))))))))
               (sep (let lp ((i 0) (n (u8vector-length raw-all)))
                      (cond ((> (+ i 4) n) n)
                            ((and (= (u8vector-ref raw-all i) 13)
                                  (= (u8vector-ref raw-all (+ i 1)) 10)
                                  (= (u8vector-ref raw-all (+ i 2)) 13)
                                  (= (u8vector-ref raw-all (+ i 3)) 10))
                             i)
                            (else (lp (+ i 1) n)))))
               (hstr (bytes->string (subu8vector raw-all 0 sep)))
               (sp1  (let lp ((i 0)) (if (char=? (string-ref hstr i) #\space) i (lp (fx+ i 1)))))
               (code (string->number (substring hstr (+ sp1 1) (+ sp1 4))))
               (bstr (if (< (+ sep 4) (u8vector-length raw-all))
                       (bytes->string (subu8vector raw-all (+ sep 4) (u8vector-length raw-all)))
                       "")))
          (values code bstr)))
      (with-catch void (lambda () (close-port conn))))))

(def (%http-json (port : :fixnum) (method : :string) (path : :string) (json-obj #f))
  (let-values (((code body) (%http-req port method path json-obj)))
    (values code (read-json (open-input-string body) %t-json-opts))))

(def (%mk-peft-entries (H : :fixnum) (M-ffn : :fixnum) (V : :fixnum)
                       (seed : :fixnum) (scale : :flonum) (meta-nb #f))
  (let ((eo (hash ("prefix" "base_model.model.model.layers.0.self_attn.o_proj")
                  ("dtype" "BF16") ("rank" 8) ("d_in" H) ("d_out" H)
                  ("a_f32" (%synth-f32 (* 8 H) seed scale))
                  ("b_f32" (%synth-f32 (* H 8) (+ seed 2) scale))
                  ("role" 'quant-recovery)))
        (eg (hash ("prefix" "base_model.model.model.layers.0.mlp.gate_proj")
                  ("dtype" "F16") ("rank" 4) ("d_in" H) ("d_out" M-ffn)
                  ("a_f32" (%synth-f32 (* 4 H) (+ seed 4) scale))
                  ("b_f32" (%synth-f32 (* M-ffn 4) (+ seed 6) scale))
                  ("role" 'task-skill)))
        (eh (hash ("prefix" "base_model.model.lm_head")
                  ("dtype" "F32") ("rank" 8) ("d_in" H) ("d_out" V)
                  ("a_f32" (%synth-f32 (* 8 H) (+ seed 8) scale))
                  ("b_f32" (%synth-f32 (* V 8) (+ seed 10) scale))
                  ("role" 'task-skill))))
    (when meta-nb (hash-put! eh "meta_norm_bps" meta-nb))
    (list eo eg eh)))

(def delta-strata-rest-and-sse-abort-e2e-test
  (test-suite "Phase 61: Yuanxu +delta-strata, Live HTTP/1.1 REST & SSE Zero-Rollback GDN Abort"

    (test-case "1. Yuanxu Server.scheduler-plane exposes 3 composable +feature contracts"
      (def sp (.get Server scheduler-plane))
      (check (.@ sp name) => 'scheduler-plane)
      (check (.@ sp runtime-plane) => 'actor-plane)
      (check (.@ (.@ sp delta-strata) requirement-id) => "REQ-DELTA-1")
      (check (.@ (.@ sp oopp-hybrid-wave) requirement-id) => "REQ-OOPP-1")
      (check (.@ (.@ sp sse-zero-rollback) requirement-id) => "REQ-EOS-1"))

    (test-case "2. parse-adapted-model-spec positive and adversarial edge cases"
      (let-values (((ok b as) (parse-adapted-model-spec "qwen4-35b-a3b")))
        (check ok => #t) (check b => "qwen4-35b-a3b") (check as => '()))
      (let-values (((ok b as) (parse-adapted-model-spec "qwen4-35b-a3b:rust-skill")))
        (check ok => #t) (check b => "qwen4-35b-a3b") (check as => '(rust-skill)))
      (let-values (((ok b as) (parse-adapted-model-spec "gemma4-26b:dq-r8+rust+ttt")))
        (check ok => #t) (check b => "gemma4-26b") (check as => '(dq-r8 rust ttt)))
      (for-each
        (lambda (bad)
          (let-values (((ok rsn _a) (parse-adapted-model-spec bad)))
            (check ok => #f) (check rsn => 'invalid-model-spec)))
        '("" ":a" "base:" "base:a+" "base:+a" "base:a++b" "a:b:c" "base:bad name")))

    (test-case "3. Live HTTP/1.1 loopback REST lifecycle: load, spoof-409, tight-swap, QSBR, seal/tamper-422 & Prometheus"
      (let* ((tmp   (or (getenv "TMPDIR" #f) "/tmp"))
             (pid-s (number->string (getpid)))
             (d-v1  (path-expand (string-append "kont-rest-v1-" pid-s) tmp))
             (d-v2  (path-expand (string-append "kont-rest-v2-" pid-s) tmp))
             (d-spf (path-expand (string-append "kont-rest-spf-" pid-s) tmp))
             (d-t99 (path-expand (string-append "kont-rest-t99-" pid-s) tmp))
             (spath (path-expand (string-append "kont-rest-seal-" pid-s ".json") tmp))
             (H 256) (M 64) (V 512)
             ;; Tight norm cap: fits 1 bundle cleanly (~1000-2000 bps), NOT 2 simultaneously!
             (e-v1  (%mk-peft-entries H M V 11 0.015))
             (e-v2  (%mk-peft-entries H M V 41 0.015))
             (e-spf (%mk-peft-entries H M V 71 5.0 1))
             (e-t99 (%mk-peft-entries H M V 91 0.015)))
        (unwind-protect
          (begin
            (write-peft-adapter-package! d-v1  e-v1  default-rank: 8 default-alpha: 8.0)
            (write-peft-adapter-package! d-v2  e-v2  default-rank: 8 default-alpha: 8.0)
            (write-peft-adapter-package! d-spf e-spf default-rank: 8 default-alpha: 8.0)
            (write-peft-adapter-package! d-t99 e-t99 default-rank: 8 default-alpha: 8.0)
            ;; Measure v1 norm to pick a tight cap that rejects v1+v2 together yet allows atomic swap!
            (let-values (((_ok b1-probe) (load-peft-adapter-package d-v1 'probe 10)))
              (let* ((n1    (.@ b1-probe total-norm-bps))
                     (tcap  (+ n1 (max 200 (quotient n1 3))))
                     (cp    (make-delta-strata-control-plane tcap #t))
                     (srv   (start-delta-strata-loopback-server! cp 0))
                     (port  (vector-ref srv 1)))
                (unwind-protect
                  (begin
                    ;; GET /v1/adapters initially empty
                    (let-values (((c0 j0) (%http-json port "GET" "/v1/adapters")))
                      (check c0 => 200)
                      (check (length (hash-get j0 "bundles")) => 0))
                    ;; POST /v1/adapters/load: spoofed meta_norm_bps=1 rejected 409 with ZERO partial leak!
                    (let-values (((cs js) (%http-json port "POST" "/v1/adapters/load"
                                            (hash ("path" d-spf) ("bundle_id" "spoof") ("domain_tag" 10)))))
                      (check cs => 409)
                      (check (hash-get js "error") => "norm-cap-exceeded"))
                    ;; POST /v1/adapters/load: clean v1 (tenant 10) -> 200!
                    (let-values (((c1 j1) (%http-json port "POST" "/v1/adapters/load"
                                            (hash ("path" d-v1) ("bundle_id" "skill-v1") ("domain_tag" 10)))))
                      (check c1 => 200)
                      (check (hash-get j1 "ok") => #t))
                    ;; Loading v2 alongside v1 overflows tight cap -> 409!
                    (let-values (((cov _jov) (%http-json port "POST" "/v1/adapters/load"
                                               (hash ("path" d-v2) ("bundle_id" "skill-v2") ("domain_tag" 10)))))
                      (check cov => 409))
                    ;; Cross-tenant swap denied -> 403!
                    (let-values (((cxt _jxt) (%http-json port "POST" "/v1/adapters/swap"
                                               (hash ("old_bundle_id" "skill-v1") ("new_path" d-v2)
                                                     ("new_bundle_id" "skill-v2") ("domain_tag" 99)))))
                      (check cxt => 403))
                    ;; Same-tenant atomic tight-cap swap v1 -> v2 at epoch 10 -> 200!
                    (let-values (((csw jsw) (%http-json port "POST" "/v1/adapters/swap"
                                              (hash ("old_bundle_id" "skill-v1") ("new_path" d-v2)
                                                    ("new_bundle_id" "skill-v2") ("domain_tag" 10)
                                                    ("epoch" 10)))))
                      (check csw => 200)
                      (check (hash-get jsw "retired_count") => 3))
                    ;; QSBR reclaim at gpu_fence_epoch=10 (<= retire_epoch=10): 0 reclaimed, 3 blocked!
                    (let-values (((cr1 jr1) (%http-json port "POST" "/v1/adapters/reclaim"
                                              (hash ("gpu_fence_epoch" 10)))))
                      (check cr1 => 200)
                      (check (hash-get jr1 "reclaimed_count") => 0)
                      (check (hash-get jr1 "qsbr_blocked_count") => 3)
                      (check (hash-get jr1 "pending_count") => 3))
                    ;; QSBR reclaim at gpu_fence_epoch=11 (> 10): all 3 reclaimed, 0 pending!
                    (let-values (((cr2 jr2) (%http-json port "POST" "/v1/adapters/reclaim"
                                              (hash ("gpu_fence_epoch" 11)))))
                      (check cr2 => 200)
                      (check (hash-get jr2 "reclaimed_count") => 3)
                      (check (hash-get jr2 "pending_count") => 0))
                    ;; Seal & verify-seal: 200 intact, 422 after 1-byte raw tamper!
                    (let-values (((csl _jsl) (%http-json port "POST" "/v1/adapters/seal"
                                               (hash ("bundle_id" "skill-v2") ("path" spath) ("domain_tag" 10)))))
                      (check csl => 200))
                    (let-values (((cv1 jv1) (%http-json port "POST" "/v1/adapters/verify-seal"
                                              (hash ("path" spath)))))
                      (check cv1 => 200)
                      (check (hash-get jv1 "verified") => #t))
                    (let* ((raw (read-file-u8vector spath))
                           (tam (u8vector-copy raw))
                           (n   (u8vector-length tam)))
                      (let lp ((i (- n 1)))
                        (when (>= i 0)
                          (let ((c (u8vector-ref tam i)))
                            (if (or (and (>= c 48) (<= c 57)) (and (>= c 97) (<= c 102)))
                              (u8vector-set! tam i (if (= c 48) 49 48))
                              (lp (- i 1))))))
                      (call-with-output-file (list path: spath truncate: #t)
                        (lambda (p) (write-subu8vector tam 0 n p))))
                    (let-values (((cv2 _jv2) (%http-json port "POST" "/v1/adapters/verify-seal"
                                               (hash ("path" spath)))))
                      (check cv2 => 422))
                    ;; Load tenant 99 adapter & verify cross-tenant /v1/adapters/resolve returns 403!
                    (let-values (((ct9 _jt9) (%http-json port "POST" "/v1/adapters/load"
                                               (hash ("path" d-t99) ("bundle_id" "t99-pkg") ("domain_tag" 99)))))
                      (check ct9 => 200))
                    (let-values (((crs _jrs) (%http-json port "POST" "/v1/adapters/resolve"
                                               (hash ("model" "qwen4:skill-v2+t99-pkg")
                                                     ("domain_tag" 10) ("layer" -1)
                                                     ("target_module" "lm_head")))))
                      (check crs => 403))
                    ;; GET /v1/adapters/metrics exposes all 5 Prometheus metrics!
                    (let-values (((cm ptxt) (%http-req port "GET" "/v1/adapters/metrics")))
                      (check cm => 200)
                      (check (%str-contains? ptxt "kontinuum_delta_strata_active_bank") => #t)
                      (check (%str-contains? ptxt "kontinuum_delta_strata_active_count") => #t)
                      (check (%str-contains? ptxt "kontinuum_delta_strata_retired_pending") => #t)
                      (check (%str-contains? ptxt "kontinuum_delta_strata_reclaimed_total") => #t)
                      (check (%str-contains? ptxt "kontinuum_delta_strata_rejected_total") => #t)))
                  (stop-delta-strata-loopback-server! srv)))))
          (%rm-dir! d-v1) (%rm-dir! d-v2) (%rm-dir! d-spf) (%rm-dir! d-t99)
          (when (file-exists? spath) (delete-file spath)))))

    (test-case "4-5. Stage-ordered SSE disconnect delimited abort (0-ULP GDN S_0!) & multi-adapter model routing"
      (let* ((tmp   (or (getenv "TMPDIR" #f) "/tmp"))
             (pid-s (number->string (getpid)))
             (d-a   (path-expand (string-append "kont-sse-a-" pid-s) tmp))
             (d-b   (path-expand (string-append "kont-sse-b-" pid-s) tmp))
             (d-o   (path-expand (string-append "kont-sse-o-" pid-s) tmp))
             (pool  (create-worker-slab-pool 8))
             (mode  (if (substrate-has-i8mm?) +i8mm-mode-smmla+ +i8mm-mode-scalar+))
             (nh 8) (T 4) (dk 32) (dv 32)
             (g-s0  (%synth-f32 (* nh dk dv) 301 0.1))
             (g-q   (%synth-f32 (* nh T dk) 307 0.2))
             (g-k   (%synth-f32 (* nh T dk) 311 0.2))
             (g-v   (%synth-f32 (* nh T dv) 313 0.2))
             (g-a   (%synth-f32-range (* nh T) 317 0.75 0.92))
             (g-b   (%synth-f32-range (* nh T) 331 0.08 0.20))
             (B 4) (nq 8) (nkv 2) (nb 16) (nk 4) (bt 16) (hd 32) (H (* nq hd))
             (a-q   (%synth-f32 (* B H) 401 0.3))
             (a-k   (%synth-f32 (* nkv nb bt hd) 409 0.1))
             (a-v   (%synth-f32 (* nkv nb bt hd) 419 0.1))
             (a-rd  (make-u32vector B 42))
             (a-kp  (u32vector 0 4 9 14))
             (a-vis (make-u8vector (* B nk) 1))
             (M-ffn 64)
             (f-x   (%synth-f32 (* B H) 503 0.4))
             (f-w   (%synth-q4k M-ffn H 509))
             (V 512) (C 16)
             (v-x   (%synth-f32 (* B H) 601 0.6))
             (v-wn  (%synth-f32 H 607 0.8))
             (v-w   (%synth-q6k V H 613))
             (v-cnd (make-u32vector C 0))
             (pre-n (:- (simd-q8-prepack-bytes B H) :fixnum))
             (spine (make-protected-spine-mask '(0 1 15)))
             (extbl (make-exfold-table '((0 9 2 10000 80))))
             (cp    (make-delta-strata-control-plane 50000 #t)))
        (let lp ((i 0)) (when (fx< i C) (u32vector-set! v-cnd i (fx+ (fx* i 29) 5)) (lp (fx+ i 1))))
        (unwind-protect
          (begin
            (write-peft-adapter-package! d-a (%mk-peft-entries H M-ffn V 101 0.02))
            (write-peft-adapter-package! d-b (%mk-peft-entries H M-ffn V 131 0.02))
            (write-peft-adapter-package! d-o (%mk-peft-entries H M-ffn V 161 0.02))
            (.call cp .load-package! d-a 'pkg-a 42)
            (.call cp .load-package! d-b 'pkg-b 42)
            (.call cp .load-package! d-o 'pkg-other 99)
            (let-values (((_1 _2 _3 oids) (.call cp .resolve-model-deltas "qwen4:pkg-a" 42 0 'o_proj))
                         ((_4 _5 _6 gids) (.call cp .resolve-model-deltas "qwen4:pkg-a" 42 0 'gate_proj))
                         ((_7 _8 _9 hids) (.call cp .resolve-model-deltas "qwen4:pkg-a" 42 -1 'lm_head)))
              (let ((mk-cfg
                      (lambda (s-buf precached-xnorm)
                        (hash ("slab_pool" pool) ("domain_tag" 42)
                              ("gdn_plan" (compile-gdn-chunk-wave-plan nh T dk dv #t 8))
                              ("gdn_s" s-buf) ("gdn_q" g-q) ("gdn_k" g-k) ("gdn_v" g-v)
                              ("gdn_alpha" g-a) ("gdn_beta" g-b)
                              ("gdn_delta" (make-f32vector (* nh T dv) 0.0))
                              ("gdn_out"   (make-f32vector (* nh T dv) 0.0))
                              ("proposed_commit_len" 3)
                              ("attn_plan" (compile-emmu-batched-super32-plan B nq nkv nb nk bt hd 42 a-rd 8))
                              ("attn_q" a-q) ("attn_k" a-k) ("attn_v" a-v)
                              ("attn_rdoms" a-rd) ("attn_kept" a-kp) ("attn_vis" a-vis)
                              ("attn_out" (make-f32vector (* B H) 0.0))
                              ("oproj_delta_ids" oids)
                              ("moe_probes" '((0 5 9 4000) (0 0 9 4000)))
                              ("ffn_plan" (compile-fused-ffn-wave-plan 'swiglu B M-ffn H 8))
                              ("ffn_x" f-x) ("ffn_wq4k" f-w)
                              ("ffn_out" (make-f32vector (* B M-ffn) 0.0))
                              ("ffn_mode" mode)
                              ("ffn_delta_ids" gids)
                              ("vocab_plan" (compile-vocab-wave-plan B V H 8 C 3.0 8))
                              ("vocab_x" v-x) ("vocab_wn" v-wn) ("vocab_eps" 1.0e-6)
                              ("vocab_x_norm" precached-xnorm)
                              ("vocab_prepack" (make-u8vector pre-n 0))
                              ("vocab_wq6k" v-w) ("vocab_cands" v-cnd)
                              ("vocab_out" (make-f32vector (* B C) 0.0))
                              ("vocab_mode" mode)
                              ("vocab_delta_ids" hids))))
                    (run-with-alive
                      (lambda (cfg alive-fn ab-box)
                        (with-oopp-effect-policy
                          (list (make-delta-strata-resolver-handler (.call cp .registry))
                                (make-exfold-cold-expert-handler spine '(2) extbl)
                                (make-epistemic-attention-telemetry-handler (make-atomic-box #f))
                                (make-epistemic-vocab-entropy-handler 'allow)
                                (make-gdn-commit-policy-handler #f)
                                (make-sse-disconnect-abort-handler alive-fn abort-count-box: ab-box))
                          (lambda () (execute-unified-hybrid-oopp-wave/sse-guarded! cfg))))))
                ;; 4a. Normal alive client -> exact commit_len=3, matches pre-cached x_norm 0-ULP!
                (let* ((s-ok1 (%f32-copy g-s0))
                       (s-ok2 (%f32-copy g-s0))
                       (s-ref (%f32-copy g-s0))
                       (xn    (compute-cached-rmsnorm-f32 v-x v-wn B H 1.0e-6))
                       (c-ok1 (mk-cfg s-ok1 #f))
                       (c-ok2 (mk-cfg s-ok2 xn))
                       (r1    (run-with-alive c-ok1 (lambda (_) #t) (make-atomic-box 0)))
                       (r2    (run-with-alive c-ok2 (lambda (_) #t) (make-atomic-box 0))))
                  (check (hash-get r1 "status") => 'committed)
                  (check (hash-get r1 "committed_len") => 3)
                  (check (hash-get (hash-get r1 "trace") "xnorm_computed_count") => 1)
                  (check (hash-get (hash-get r2 "trace") "xnorm_computed_count") => 0)
                  (check (%f32-bit-eq? (hash-get c-ok1 "vocab_out") (hash-get c-ok2 "vocab_out")) => #t)
                  (execute-gdn-wy-fused-fanout!
                    (compile-gdn-chunk-wave-plan nh T dk dv #f 8)
                    s-ref g-q g-k g-v g-a g-b
                    (make-f32vector (* nh T dv) 0.0) (make-f32vector (* nh T dv) 0.0) pool 3)
                  (check (%f32-bit-eq? s-ok1 s-ref) => #t))
                ;; 4b. Disconnect after Stage 1 -> skips 4 stages, FFN/Vocab NEVER run, S_0 0-ULP!
                (let* ((s1 (%f32-copy g-s0))
                       (ab (make-atomic-box 0))
                       (r  (run-with-alive (mk-cfg s1 #f) (lambda (k) (< k 1)) ab)))
                  (check (hash-get r "status") => 'aborted-sse-disconnect)
                  (check (hash-get r "abort_after_stage") => 1)
                  (check (hash-get r "stages_skipped") => 4)
                  (check (hash-get r "committed_len") => 0)
                  (check (atomic-box-ref ab) => 1)
                  (check (hash-get (hash-get r "trace") "super32_ran") => #f)
                  (check (hash-get (hash-get r "trace") "ffn_ran") => #f)
                  (check (hash-get (hash-get r "trace") "vocab_ran") => #f)
                  (check (%f32-bit-eq? s1 g-s0) => #t))
                ;; 4c. Disconnect after Stage 3 -> skips 2 stages, Vocab NEVER runs, S_0 0-ULP!
                (let* ((s3 (%f32-copy g-s0))
                       (r  (run-with-alive (mk-cfg s3 #f) (lambda (k) (< k 3)) (make-atomic-box 0))))
                  (check (hash-get r "status") => 'aborted-sse-disconnect)
                  (check (hash-get r "stages_skipped") => 2)
                  (check (hash-get (hash-get r "trace") "ffn_ran") => #t)
                  (check (hash-get (hash-get r "trace") "vocab_ran") => #f)
                  (check (%f32-bit-eq? s3 g-s0) => #t))
                ;; 4d. Disconnect right before Stage 5 -> skips commit, S_0 literally 0-ULP!
                (let* ((s4 (%f32-copy g-s0))
                       (r  (run-with-alive (mk-cfg s4 #f) (lambda (k) (< k 4)) (make-atomic-box 0))))
                  (check (hash-get r "status") => 'aborted-sse-disconnect)
                  (check (hash-get r "stages_skipped") => 1)
                  (check (hash-get (hash-get r "trace") "vocab_ran") => #t)
                  (check (hash-get (hash-get r "trace") "gdn_commit_ran") => #f)
                  (check (%f32-bit-eq? s4 g-s0) => #t)))
              ;; 5. Multi-adapter OpenAI `model: "qwen4:pkg-a+pkg-b"` live Q6_K + cross-tenant 403!
              (let ((vp   (compile-vocab-wave-plan B V H 8 C 3.0 8))
                    (pre  (make-u8vector pre-n 0))
                    (outm (make-f32vector (* B C) 0.0))
                    (cb-ok (make-atomic-box 0))
                    (cb-no (make-atomic-box 0)))
                (let-values (((code base dids)
                              (execute-adapted-model-sparse-vocab!
                                cp "qwen4-35b:pkg-a+pkg-b" 42 vp v-x v-wn 1.0e-6 pre v-w v-cnd outm pool
                                mode base-calls-box: cb-ok)))
                  (check code => 200)
                  (check base => "qwen4-35b")
                  (check (length dids) => 2)
                  (check (atomic-box-ref cb-ok) => 1))
                (let-values (((code rsn _d)
                              (execute-adapted-model-sparse-vocab!
                                cp "qwen4-35b:pkg-a+pkg-other" 42 vp v-x v-wn 1.0e-6 pre v-w v-cnd outm pool
                                mode base-calls-box: cb-no)))
                  (check code => 403)
                  (check rsn => 'cross-tenant-denied)
                  ;; ZERO C11 kernel calls on cross-tenant denial!
                  (check (atomic-box-ref cb-no) => 0)))))
          (%rm-dir! d-a) (%rm-dir! d-b) (%rm-dir! d-o))))

    (test-case "6. REST UTF-8 multi-byte byte-exact framing & HTTP 413 Payload Too Large guard"
      (let* ((cp   (make-delta-strata-control-plane 10000 #t))
             (srv  (start-delta-strata-loopback-server! cp 0 max-body-bytes: 256))
             (port (vector-ref srv 1)))
        (unwind-protect
          (begin
            ;; Multi-byte UTF-8 model string (byte-length > char-length!) round-trips cleanly!
            (let-values (((cu ju) (%http-json port "POST" "/v1/adapters/resolve"
                                    (hash ("model" "模型-qwen4-αβγ")
                                          ("domain_tag" 10) ("layer" -1)
                                          ("target_module" "lm_head")))))
              (check cu => 200)
              (check (hash-get ju "base_model") => "模型-qwen4-αβγ"))
            ;; Oversized JSON payload (> 256 bytes) fails closed with HTTP 413!
            (let* ((big-str (make-string 320 #\x)))
              (let-values (((c413 j413) (%http-json port "POST" "/v1/adapters/resolve"
                                          (hash ("model" big-str)
                                                ("domain_tag" 10) ("layer" -1)
                                                ("target_module" "lm_head")))))
                (check c413 => 413)
                (check (hash-get j413 "error") => "payload-too-large"))))
          (stop-delta-strata-loopback-server! srv))))

    (test-case "7. Tri-tier pressure-adaptive KV effect: FP32 -> FP16 (ADR-0101) -> Q8_0 I8MM (ADR-0102) + auto quant-recovery LoRA"
      (let* ((pool  (create-worker-slab-pool 9))
             (mode  (if (substrate-has-i8mm?) +i8mm-mode-smmla+ +i8mm-mode-scalar+))
             (nh 8) (T 4) (dk 32) (dv 32)
             (g-s0  (%synth-f32 (* nh dk dv) 801 0.1))
             (g-q   (%synth-f32 (* nh T dk) 809 0.2))
             (g-k   (%synth-f32 (* nh T dk) 811 0.2))
             (g-v   (%synth-f32 (* nh T dv) 821 0.2))
             (g-a   (%synth-f32-range (* nh T) 823 0.75 0.92))
             (g-b   (%synth-f32-range (* nh T) 827 0.08 0.20))
             ;; Even GQA ratio (8Q / 2KV = 4) for ADR-0101 FP16 & ADR-0102 INT8 I8MM 2D
             (B 4) (nq 8) (nkv 2) (nb 16) (nk 4) (bt 16) (hd 32) (H (* nq hd))
             (kv-sz (* nkv nb bt hd))
             (tok-sz (* nkv nb bt))
             (a-q   (make-f32vector (* B H) 0.25))
             (a-k32 (make-f32vector kv-sz 0.25))
             (a-v32 (make-f32vector kv-sz 0.125))
             (kmin  (make-u16vector (* nkv nb hd) (flonum->f16-bits -0.05)))
             (kmax  (make-u16vector (* nkv nb hd) (flonum->f16-bits 0.05)))
             (bdom  (make-u32vector (* nkv nb) 42))
             (bseq  (make-u32vector (* nkv nb) 4))
             (ks16  (make-u16vector kv-sz (flonum->f16-bits 0.25)))
             (vs16  (make-u16vector kv-sz (flonum->f16-bits 0.125)))
             (ki8   (make-u8vector kv-sz 0))
             (vi8   (make-u8vector kv-sz 0))
             (ksc   (make-f32vector tok-sz 0.0))
             (vsc   (make-f32vector tok-sz 0.0))
             (a-rd  (make-u32vector B 42))
             (a-kp  (u32vector 0 1 14 15))
             (a-vis (make-u8vector (* B nk) 1))
             (M-ffn 64) (V 512) (C 16)
             (f-x   (%synth-f32 (* B H) 829 0.3))
             (f-w   (%synth-q4k M-ffn H 839))
             (v-x   (%synth-f32 (* B H) 853 0.5))
             (v-wn  (%synth-f32 H 857 0.8))
             (v-w   (%synth-q6k V H 859))
             (v-cnd (make-u32vector C 0))
             (pre-n (:- (simd-q8-prepack-bytes B H) :fixnum))
             (spine (make-protected-spine-mask '(0 1 15)))
             (extbl (make-exfold-table '((0 9 2 10000 80))))
             (reg   (make-delta-stratum-registry 20000 #t))
             (d-rec (make-delta-stratum 'qrec-oproj 'quant-recovery 4 H H
                      scale-bps: 10000 scale-f32: 1.0 alpha: 4.0 norm-bps: 400
                      domain-tag: 42 layer: 0 target-module: 'o_proj dtype: 'bf16
                      a-f32: (%synth-f32 (* 4 H) 863 0.02)
                      b-f32: (%synth-f32 (* H 4) 877 0.02))))
        (let lp ((i 0)) (when (fx< i C) (u32vector-set! v-cnd i (fx* i 23)) (lp (fx+ i 1))))
        (quantize-emmu-int8-kv-slab! a-k32 tok-sz hd ki8 ksc)
        (quantize-emmu-int8-kv-slab! a-v32 tok-sz hd vi8 vsc)
        ;; Poison pruned cold block 5 in FP16 with qNaN (#x7E00) -> ZERO NaN leak!
        (let kh-lp ((kh 0))
          (when (fx< kh nkv)
            (let ((base (* (+ (* kh nb) 5) (* bt hd))))
              (let ilp ((i 0))
                (when (fx< i (* bt hd))
                  (u16vector-set! ks16 (+ base i) #x7E00)
                  (u16vector-set! vs16 (+ base i) #x7E00)
                  (ilp (fx+ i 1)))))
            (kh-lp (fx+ kh 1))))
        (.call reg .hot-load! d-rec)
        (let* ((mk-cfg
                 (lambda (press workers s-buf)
                   (hash ("slab_pool" pool) ("domain_tag" 42)
                         ("kv_backend_select?" #t) ("host_pressure" press)
                         ("gdn_plan" (compile-gdn-chunk-wave-plan nh T dk dv #t workers))
                         ("gdn_s" s-buf) ("gdn_q" g-q) ("gdn_k" g-k) ("gdn_v" g-v)
                         ("gdn_alpha" g-a) ("gdn_beta" g-b)
                         ("gdn_delta" (make-f32vector (* nh T dv) 0.0))
                         ("gdn_out"   (make-f32vector (* nh T dv) 0.0))
                         ("proposed_commit_len" 2)
                         ("attn_plan" (compile-emmu-batched-super32-plan B nq nkv nb nk bt hd 42 a-rd workers))
                         ("attn_fp16_plan" (compile-emmu-fp16-kv-2d-plan B nq nkv nb bt hd 42 a-rd 2 2 0.4 workers))
                         ("attn_int8_plan" (compile-emmu-int8-i8mm-kv-2d-plan B nq nkv nb bt hd 42 a-rd 2 2 0.4 workers))
                         ("attn_q" a-q) ("attn_k" a-k32) ("attn_v" a-v32)
                         ("attn_k_min_u16" kmin) ("attn_k_max_u16" kmax)
                         ("attn_blk_dom_u32" bdom) ("attn_blk_seq_u32" bseq)
                         ("attn_k_slab_u16" ks16) ("attn_v_slab_u16" vs16)
                         ("attn_k_slab_u8" ki8) ("attn_k_scales_f32" ksc)
                         ("attn_v_slab_u8" vi8) ("attn_v_scales_f32" vsc)
                         ("attn_kept_out" (make-u32vector (fxarithmetic-shift-right nq 1) 0))
                         ("attn_rdoms" a-rd) ("attn_kept" a-kp) ("attn_vis" a-vis)
                         ("attn_out" (make-f32vector (* B H) 0.0))
                         ("moe_probes" '((0 5 9 4000)))
                         ("ffn_plan" (compile-fused-ffn-wave-plan 'swiglu B M-ffn H workers))
                         ("ffn_x" f-x) ("ffn_wq4k" f-w) ("ffn_out" (make-f32vector (* B M-ffn) 0.0))
                         ("ffn_mode" mode)
                         ("vocab_plan" (compile-vocab-wave-plan B V H 8 C 3.0 workers))
                         ("vocab_x" v-x) ("vocab_wn" v-wn) ("vocab_eps" 1.0e-6)
                         ("vocab_prepack" (make-u8vector pre-n 0))
                         ("vocab_wq6k" v-w) ("vocab_cands" v-cnd) ("vocab_out" (make-f32vector (* B C) 0.0))
                         ("vocab_mode" mode))))
               (run-p
                 (lambda (cfg alive-fn)
                   (with-oopp-effect-policy
                     (list (make-delta-strata-resolver-handler reg)
                           (make-exfold-cold-expert-handler spine '(2) extbl)
                           (make-pressure-adaptive-kv-backend-handler
                             recovery-delta-ids-fp16: '(qrec-oproj)
                             recovery-delta-ids-int8: '(qrec-oproj))
                           (make-epistemic-attention-telemetry-handler (make-atomic-box #f))
                           (make-epistemic-vocab-entropy-handler 'allow)
                           (make-gdn-commit-policy-handler #f)
                           (make-sse-disconnect-abort-handler alive-fn))
                     (lambda () (execute-unified-hybrid-oopp-wave/sse-guarded! cfg)))))
               (c0  (mk-cfg 0 8 (%f32-copy g-s0)))
               (c1  (mk-cfg 1 8 (%f32-copy g-s0)))
               (c2a (mk-cfg 2 1 (%f32-copy g-s0)))
               (c2b (mk-cfg 2 8 (%f32-copy g-s0)))
               (r0  (run-p c0  (lambda (_) #t)))
               (r1  (run-p c1  (lambda (_) #t)))
               (r2a (run-p c2a (lambda (_) #t)))
               (r2b (run-p c2b (lambda (_) #t)))
               (b0  (hash-get (hash-get r0  "trace") "attn_kv_bytes"))
               (b1  (hash-get (hash-get r1  "trace") "attn_kv_bytes"))
               (b2  (hash-get (hash-get r2b "trace") "attn_kv_bytes")))
          (check (hash-get (hash-get r0  "trace") "attn_backend") => 'fp32-batched-super32)
          (check (hash-get (hash-get r1  "trace") "attn_backend") => 'fp16-kv-2d-super32)
          (check (hash-get (hash-get r2b "trace") "attn_backend") => 'int8-i8mm-kv-2d-super32)
          ;; Automatic quant-recovery LoRA co-dispatch on compressed tiers only!
          (check (hash-get (hash-get r0  "trace") "quant_recovery_applied") => #f)
          (check (hash-get (hash-get r1  "trace") "quant_recovery_applied") => #t)
          (check (hash-get (hash-get r2b "trace") "quant_recovery_applied") => #t)
          ;; Exact 4x / 2x strict Plane-B KV DRAM ordering (Lean Thm 11)!
          (check (< b2 b1) => #t)
          (check (< b1 b0) => #t)
          (check (= b0 (* 2 b1)) => #t)
          (check (= b0 (* 4 b2)) => #t)
          ;; FP16 qNaN cold-block poison causes ZERO NaN leak!
          (let ((o1 (hash-get c1 "attn_out")))
            (check (let lp ((i 0))
                     (or (fx>= i (f32vector-length o1))
                         (and (flfinite? (f32vector-ref o1 i)) (lp (fx+ i 1)))))
                   => #t))
          ;; INT8 I8MM SMMLA 1W == 8W literal 0-ULP bit-identity!
          (check (%f32-bit-eq? (hash-get c2a "attn_out") (hash-get c2b "attn_out")) => #t)
          ;; SSE disconnect right after Stage 2 INT8-KV skips 3 stages & leaves GDN S_0 0-ULP!
          (let* ((sab (%f32-copy g-s0))
                 (rab (run-p (mk-cfg 2 8 sab) (lambda (k) (< k 2)))))
            (check (hash-get rab "status") => 'aborted-sse-disconnect)
            (check (hash-get rab "stages_skipped") => 3)
            (check (hash-get (hash-get rab "trace") "attn_backend") => 'int8-i8mm-kv-2d-super32)
            (check (%f32-bit-eq? sab g-s0) => #t)))))))
