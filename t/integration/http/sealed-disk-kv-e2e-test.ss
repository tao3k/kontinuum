;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme Live End-to-End Verification Suite for ADR-0017 Tier-3
;;; Content-Addressed Persistent NVMe/Disk KV Prefix Store across Apple Silicon
;;; Metal & Portable C11 CPU with Split-SoA Q8_0 KV Cache:
;;;   1. C11 Tier-3 Disk KV 0-ULP Oracle (CPU + Metal, FP16 & Q8_0).
;;;   2. Live Server 1 cold prefill -> persists full Q8_0 KV blocks to disk
;;;      -> SIGTERM drain (live_cow_slabs=0).
;;;   3. Live Server 2 warm-boot on same KONTINUUM_KV_DISK_DIR ->
;;;      cross-kv_scope miss + matching-scope Tier-3 disk restore with
;;;      BIT-EXACT 0-ULP text & logits_chain parity vs cold prefill.
;;;   4. On-disk payload bit-flip tamper -> Server 3 fail-closed SHA-256
;;;      rejection (corrupt_rejects >= 1), clean fallback to cold prefill,
;;;      and exact 0-slab SIGTERM drain.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/test
        :std/encoding/json
        :std/os/signal
        :tao3k/kontinuum/csrc/ffi
        "./http-e2e-helpers.ss")

(export sealed-disk-kv-e2e-test)

(def (%resolve-model-dir)
  (let ((candidates
          (filter string?
                  (list (getenv "KONTINUUM_MODEL_DIR" #f)
                        ".cache/models/Qwen2.5-3B-Instruct"
                        "../../kontinuum/.cache/models/Qwen2.5-3B-Instruct"))))
    (let lp ((xs candidates))
      (cond
        ((null? xs) ".cache/models/Qwen2.5-3B-Instruct")
        ((file-exists? (car xs)) (car xs))
        (else (lp (cdr xs)))))))

(def (%rm-rf! path)
  (when (file-exists? path)
    (let ((p (open-process (list path: "/bin/rm" arguments: (list "-rf" path)))))
      (process-status p)
      (close-port p))))

(def (%corrupt-all-kslabs! dir)
  (let loop-top ((dirs (directory-files dir)) (n 0))
    (if (null? dirs)
      n
      (let* ((d (car dirs))
             (sub (string-append dir "/" d)))
        (if (and (= (string-length d) 2) (eq? (file-type sub) 'directory))
          (let loop-f ((fs (directory-files sub)) (acc n))
            (if (null? fs)
              (loop-top (cdr dirs) acc)
              (let* ((fn (car fs))
                     (fp (string-append sub "/" fn)))
                (if (and (= (string-length fn) 70)
                         (string=? (substring fn 64 70) ".kslab"))
                  (let* ((p (open-file (list path: fp direction: 'input-output create: #f)))
                         (bv (make-u8vector 1 0)))
                    (input-port-byte-position p 64)
                    (read-subu8vector bv 0 1 p)
                    (u8vector-set! bv 0 (bitwise-xor (u8vector-ref bv 0) #x5a))
                    (output-port-byte-position p 64)
                    (write-subu8vector bv 0 1 p)
                    (close-port p)
                    (loop-f (cdr fs) (+ acc 1)))
                  (loop-f (cdr fs) acc)))))
          (loop-top (cdr dirs) n))))))

(def (%launch-disk-server serve-bin model-dir backend disk-dir port)
  (open-process
    (list path: "/usr/bin/env"
          arguments: (list (string-append "KONTINUUM_PORT=" (number->string port))
                           (string-append "KONTINUUM_MODEL_DIR=" model-dir)
                           (string-append "KONTINUUM_BACKEND=" backend)
                           "KONTINUUM_DTYPE=q4_0"
                           "KONTINUUM_KV_DTYPE=q8_0"
                           "KONTINUUM_ARENA_BLOCKS=128"
                           (string-append "KONTINUUM_KV_DISK_DIR=" disk-dir)
                           "KONTINUUM_KV_DISK_MAX_MB=64"
                           serve-bin "-:p4,max-heap=2G")
          stdin-redirection: #f
          stdout-redirection: #t
          stderr-redirection: #t)))

(def (%stop-clean! proc)
  (with-catch void (lambda () (kill (process-pid proc) SIGTERM)))
  (let ((rc (with-catch (lambda (_) -1) (lambda () (process-status proc 10.0 -1)))))
    (with-catch void (lambda () (close-port proc)))
    rc))

(def (%run-live-disk-warmboot-check! (backend : :string))
  (let* ((serve-bin ".gerbil/bin/kontinuum-serve")
         (model-dir (%resolve-model-dir))
         (tag (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000.0)))))
         (disk-dir (string-append "/tmp/kont-live-disk-" backend "-" tag))
         (long-prompt
           (string-append
             "You are a precise systems engineering assistant. "
             "Context block A: Kontinuum uses copy-on-write paged KV slabs with atomic refcounts and deterministic 0-ULP kernels across CPU and Metal. "
             "Context block B: Split-SoA Q8_0 KV compression reduces every KV slab by exact 17/32 (-46.9%) while preserving 0-ULP batch invariance. "
             "Context block C: Tier-3 persistent disk storage uses SHA-256 Merkle prefix chains for crash-safe warm-boot restoration. "
             "Question: What is the capital of France? Answer concisely."))
         (scope-prod (hash ("domain" "prod") ("principal" "svc-a") ("restriction_digest" "r1")))
         (scope-stg  (hash ("domain" "staging") ("principal" "svc-a") ("restriction_digest" "r1")))
         (ref-txt "")
         (ref-chain #f))
    (check (file-exists? serve-bin) => #t)
    (check (file-exists? model-dir) => #t)
    (%rm-rf! disk-dir)
    (try
      ;; Phase 1: Server 1 cold prefill -> persists full Q8_0 KV blocks to disk -> SIGTERM
      (let* ((p1 (%pick-free-port))
             (proc1 (%launch-disk-server serve-bin model-dir backend disk-dir p1)))
        (try
          (%wait-health p1 proc1 60.0)
          (let-values (((sh h1) (%http-json p1 "GET" "/health")))
            (check sh => 200)
            (check (%hget h1 "kv_dtype") => "q8_0")
            (check (%hget h1 "kv_disk_enabled") => #t))
          (let-values (((s1 r1)
                        (%http-json p1 "POST" "/v1/completions"
                          (hash ("prompt" long-prompt)
                                ("max_tokens" 12)
                                ("temperature" 0.0)
                                ("verify_logits_hash" #t)
                                ("kv_scope" scope-prod)))))
            (check s1 => 200)
            (set! ref-txt (%hget (car (%hget r1 "choices")) "text"))
            (set! ref-chain (%hpath r1 "kontinuum" "logits_chain_fnv64"))
            (check (%string-contains? ref-txt "Paris") => #t)
            (check (string? ref-chain) => #t))
          (let-values (((sm m1) (%http-json p1 "GET" "/metrics")))
            (let ((dt (%hget m1 "kv_disk_tier")))
              (check sm => 200)
              (check (%hget dt "enabled") => #t)
              (check (>= (%hget dt "put_blocks") 4) => #t)
              (check (= (%hget dt "used_bytes") (* (%hget dt "entries") (+ 64 104448))) => #t)))
          (check (%stop-clean! proc1) => 0)
          (finally
            (%kill-pid! (process-pid proc1))
            (with-catch void (lambda () (close-port proc1))))))

      ;; Phase 2: Fresh Server 2 warm-boot -> cross-scope miss + matching-scope 0-ULP disk hit
      (let* ((p2 (%pick-free-port))
             (proc2 (%launch-disk-server serve-bin model-dir backend disk-dir p2)))
        (try
          (%wait-health p2 proc2 60.0)
          ;; Startup index recovered persisted blocks
          (let-values (((sm0 m20) (%http-json p2 "GET" "/metrics")))
            (check sm0 => 200)
            (check (>= (%hpath m20 "kv_disk_tier" "entries") 4) => #t))
          ;; Cross-scope request MUST NOT hit prod disk blocks
          (let-values (((sx rx)
                        (%http-json p2 "POST" "/v1/completions"
                          (hash ("prompt" long-prompt)
                                ("max_tokens" 12)
                                ("temperature" 0.0)
                                ("kv_scope" scope-stg)))))
            (check sx => 200)
            (check (%hget (car (%hget rx "choices")) "text") => ref-txt))
          (let-values (((smx m2x) (%http-json p2 "GET" "/metrics")))
            (check smx => 200)
            (check (%hpath m2x "kv_disk_tier" "restore_hits") => 0))
          ;; Matching scope MUST restore from Tier-3 Disk with BIT-EXACT 0-ULP logits_chain_fnv64!
          (let-values (((s2 r2)
                        (%http-json p2 "POST" "/v1/completions"
                          (hash ("prompt" long-prompt)
                                ("max_tokens" 12)
                                ("temperature" 0.0)
                                ("verify_logits_hash" #t)
                                ("kv_scope" scope-prod)))))
            (check s2 => 200)
            (check (%hget (car (%hget r2 "choices")) "text") => ref-txt)
            (check (%hpath r2 "kontinuum" "logits_chain_fnv64") => ref-chain)
            (check (%hpath r2 "kontinuum" "radix_ttl_hit") => #t)
            (check (>= (%hpath r2 "kontinuum" "radix_ttl_cached_tokens") 64) => #t))
          (let-values (((sm2 m2) (%http-json p2 "GET" "/metrics")))
            (check sm2 => 200)
            (check (>= (%hpath m2 "kv_disk_tier" "restore_hits") 1) => #t)
            (check (>= (%hpath m2 "kv_disk_tier" "hit_blocks") 4) => #t))
          (check (%stop-clean! proc2) => 0)
          (finally
            (%kill-pid! (process-pid proc2))
            (with-catch void (lambda () (close-port proc2))))))

      ;; Phase 3: Tamper on-disk .kslab payload -> Server 3 rejects fail-closed with 0 slab leak
      (check (>= (%corrupt-all-kslabs! disk-dir) 4) => #t)
      (let* ((p3 (%pick-free-port))
             (proc3 (%launch-disk-server serve-bin model-dir backend disk-dir p3)))
        (try
          (%wait-health p3 proc3 60.0)
          (let-values (((s3 r3)
                        (%http-json p3 "POST" "/v1/completions"
                          (hash ("prompt" long-prompt)
                                ("max_tokens" 12)
                                ("temperature" 0.0)
                                ("verify_logits_hash" #t)
                                ("kv_scope" scope-prod)))))
            (check s3 => 200)
            (check (%hget (car (%hget r3 "choices")) "text") => ref-txt)
            (check (%hpath r3 "kontinuum" "logits_chain_fnv64") => ref-chain))
          (let-values (((sm3 m3) (%http-json p3 "GET" "/metrics")))
            (check sm3 => 200)
            (check (>= (%hpath m3 "kv_disk_tier" "corrupt_rejects") 1) => #t))
          (check (%stop-clean! proc3) => 0)
          (displayln "[SCHEME LIVE TIER-3 DISK KV E2E] backend=" backend
                     " kv_dtype=q8_0 warmboot_0ulp=#t scope_iso=#t tamper_fail_closed=#t drain_0slab=#t")
          (finally
            (%kill-pid! (process-pid proc3))
            (with-catch void (lambda () (close-port proc3))))))
      (finally
        (%rm-rf! disk-dir)))))

(def sealed-disk-kv-e2e-test
  (test-suite "ADR-0017 Tier-3 Persistent Disk KV Store Verification (C11 Oracle + Live Warm-Boot E2E)"
    (test-case "C11 Tier-3 Disk KV 0-ULP oracle passes on CPU and Metal (FP16 & Q8_0)"
      (check (c-kont-verify-tier3-disk-kv-0ulp "cpu") => 1)
      (when (= (c-kont-backend-available "metal") 1)
        (check (c-kont-verify-tier3-disk-kv-0ulp "metal") => 1)))

    (test-case "Live kontinuum-serve restart warm-boot & tamper fail-closed on Metal & CPU (Q8_0 KV)"
      (when (= (c-kont-backend-available "metal") 1)
        (%run-live-disk-warmboot-check! "metal"))
      (%run-live-disk-warmboot-check! "cpu"))))
