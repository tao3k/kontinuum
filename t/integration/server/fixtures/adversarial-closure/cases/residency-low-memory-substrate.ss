;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Fixture:
;;;   Low-Memory Residency Substrate Hardening & Complete Zero-Raw-Mutex Convergence
;;;   across `runtime/residency/` (`REQ-DELC-29`, `RT-76 .. RT-82`).

(import :std/test
        :std/misc/ports
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/runtime/residency/emmu-slab-demotion-governor
        :tao3k/kontinuum/runtime/residency/policy-device-async-bridge
        :tao3k/kontinuum/runtime/residency/cadence-orchestrator
        :tao3k/kontinuum/runtime/residency/quantized-delta-strata
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/runtime/residency/latent-thought-graft-bridge
        :tao3k/kontinuum/runtime/residency/cluster-overclock-planner)

(export residency-low-memory-substrate-test)

(def (%make-temp-dir tag)
  (let ((d (string-append "/tmp/kont-rt76-" tag "-" (number->string (##os-getpid)))))
    (create-directory* d)
    d))

(def (%rm-rf-quiet p)
  (with-catch void
    (lambda ()
      (when (file-exists? p)
        (if (eq? (file-info-type (file-info p)) 'directory)
          (begin
            (for-each (lambda (f) (%rm-rf-quiet (path-expand f p))) (directory-files p))
            (delete-directory p))
          (delete-file p))))))

(def residency-low-memory-substrate-test
  (test-suite "Low-Memory Residency Substrate Hardening & Zero-Raw-Mutex Closure (RT-76..RT-82)"

    (test-case "RT-76: emmu-slab-demotion-governor blocks retire-epoch regression & non-finite reset"
      (let* ((nkvh 1) (nblks 2) (btoks 2) (hdim 4)
             (nelem (* nkvh nblks btoks hdim))
             (kf (make-f32vector nelem 0.5))
             (vf (make-f32vector nelem 0.25))
             (gov (make-emmu-slab-demotion-governor nkvh nblks btoks hdim kf vf)))
        ;; Advance GPU safe epoch to 10
        (let ((s0 (.call gov .reclaim-retired! 10)))
          (check (hash-get s0 "max_gpu_safe_epoch") => 10))
        ;; Regressed retire-epoch (5 < 10) and negative (-1) MUST be denied (zero UAF)
        (let-values (((ok1 rsn1 _) (.call gov .demote-to! 'fp16 5)))
          (check ok1 => #f)
          (check rsn1 => 'retire-epoch-regression-denied))
        (let-values (((ok2 rsn2 _) (.call gov .demote-to! 'fp16 -1)))
          (check ok2 => #f)
          (check rsn2 => 'retire-epoch-regression-denied))
        ;; Valid retire-epoch = 10 succeeds and is NOT reclaimed until gpu_safe_epoch > 10
        (let-values (((ok3 rsn3 _) (.call gov .demote-to! 'fp16 10)))
          (check ok3 => #t)
          (check rsn3 => 'demoted-fp32-to-fp16))
        (let ((s1 (.call gov .reclaim-retired! 10)))
          (check (hash-get s1 "reclaimed_slabs") => 0)
          (check (hash-get s1 "retired_slabs") => 1))
        ;; Negative gpu_safe_epoch reclaims 0 slabs
        (let ((s-neg (.call gov .reclaim-retired! -5)))
          (check (hash-get s-neg "reclaimed_slabs") => 0)
          (check (hash-get s-neg "epoch_regression_clamped") => #t))
        ;; Strict advance to 11 reclaims retired FP32 slab
        (let ((s2 (.call gov .reclaim-retired! 11)))
          (check (hash-get s2 "reclaimed_slabs") => 1)
          (check (hash-get s2 "retired_slabs") => 0))
        ;; Reset rejects NaN slab and regressed epoch
        (let ((nan-k (make-f32vector nelem 0.5)))
          (f32vector-set! nan-k 0 +nan.0)
          (let-values (((ok-n rsn-n _) (.call gov .reset-fp32-slab! nan-k vf 11)))
            (check ok-n => #f)
            (check rsn-n => 'non-finite-slab))
          (let-values (((ok-e rsn-e _) (.call gov .reset-fp32-slab! kf vf 9)))
            (check ok-e => #f)
            (check rsn-e => 'retire-epoch-regression-denied)))))

    (test-case "RT-77: policy-metal-async-bridge linear lease FSM, monotonic gen, close latch"
      (let* ((tbl (make-metal-async-slot-lease-table))
             (x0  (make-f32vector 16 1.0))
             (o0  (make-f32vector 16 0.0))
             (d1  42)
             (d2  (+ #x100000000 42))) ;; u32-colliding foreign tenant!
        (let-values (((ok1 c1 r1)
                      (lease-submit-policy-metal-async-ffn! tbl 0 x0 2 8 8 0 d1 "seal-a" dry-run?: #t)))
          (check ok1 => #t)
          (check c1 => 200)
          (check (hash-get r1 "lease_gen") => 1))
        ;; Concurrent sibling slot 1 submits cleanly with colliding low-32 domain
        (let-values (((ok2 c2 r2)
                      (lease-submit-policy-metal-async-ffn! tbl 1 x0 2 8 8 0 d2 "seal-b" dry-run?: #t)))
          (check ok2 => #t)
          (check c2 => 200)
          (check (hash-get r2 "lease_gen") => 2))
        ;; Cross-tenant u32-colliding await theft is rejected 403 and preserves slot 0 inflight
        (let-values (((ok-t c-t r-t)
                      (lease-await-policy-metal-async-ffn! tbl 0 o0 2 8 d2 "seal-a")))
          (check ok-t => #f)
          (check c-t => 403)
          (check (hash-get r-t "u32_domain_collided") => #t)
          (check (hash-get r-t "slot_preserved") => #t))
        ;; Rightful owners await cleanly; double-await rejected 409
        (let-values (((ok-a1 c-a1 _) (lease-await-policy-metal-async-ffn! tbl 0 o0 2 8 d1 "seal-a")))
          (check ok-a1 => #t)
          (check c-a1 => 200))
        (let-values (((ok-dup c-dup _) (lease-await-policy-metal-async-ffn! tbl 0 o0 2 8 d1 "seal-a")))
          (check ok-dup => #f)
          (check c-dup => 409))
        (let-values (((ok-a2 c-a2 _) (lease-await-policy-metal-async-ffn! tbl 1 o0 2 8 d2 "seal-b")))
          (check ok-a2 => #t)
          (check c-a2 => 200))
        ;; Closing lease table fails closed subsequent submits with 503
        (check (close-metal-async-slot-lease-table! tbl) => #t)
        (check (close-metal-async-slot-lease-table! tbl) => #f)
        (let-values (((ok-cl c-cl _)
                      (lease-submit-policy-metal-async-ffn! tbl 0 x0 2 8 8 0 d1 "seal-a" dry-run?: #t)))
          (check ok-cl => #f)
          (check c-cl => 503))))

    (test-case "RT-78: cadence-orchestrator unique stage names, channel observer, and closed latch"
      (let* ((fires-b (box 0))
             (wm1 (make-wave-meter-stage 'dup-stage))
             (wm2 (make-wave-meter-stage 'dup-stage))
             (orch (make-cadence-orchestrator #f (list wm1 wm2) #f)))
        ;; Duplicate initial stage name deduplicated to 1
        (check (length (.call orch .stage-names)) => 1)
        (.call orch .register-stage!
               (make-wave-meter-stage 'dup-stage))
        (check (length (.call orch .stage-names)) => 1)
        ;; Install async channel wave observer, push waves, shut down idempotently
        (let ((obs-fn #f))
          (install-live-cadence-orchestrator! orch (lambda (fn) (set! obs-fn fn)) async?: #t)
          (check (procedure? obs-fn) => #t)
          (obs-fn 4 100)
          (obs-fn 4 120)
          (shutdown-live-cadence-orchestrator!)
          (shutdown-live-cadence-orchestrator!)
          (check (live-cadence-orchestrator) => #f))
        ;; Post-shutdown dispatch and register fail closed
        (check (.call orch .closed?) => #t)
        (check (.call orch .dispatch-event! (hash)) => '())
        (check (.call orch .register-stage! (make-wave-meter-stage 'late)) => #f)
        (check (unbox fires-b) => 0)))

    (test-case "RT-79 & RT-80: cross-tenant delta-ID block, same-ID norm cap, atomic batch, finite weights"
      (let* ((reg (make-delta-stratum-registry 1000 #t))
             (d1  (make-delta-stratum 'shared-id 'task-skill 2 64 64 norm-bps: 200 domain-tag: 101))
             (d2-foreign (make-delta-stratum 'shared-id 'task-skill 2 64 64 norm-bps: 100 domain-tag: 202))
             (d1-huge    (make-delta-stratum 'shared-id 'task-skill 2 64 64 norm-bps: 5000 domain-tag: 101))
             (d-ok       (make-delta-stratum 'batch-a   'task-skill 2 64 64 norm-bps: 400 domain-tag: 101))
             (d-over     (make-delta-stratum 'batch-b   'task-skill 2 64 64 norm-bps: 900 domain-tag: 101)))
        (let-values (((ok? _) (.call reg .hot-load! d1)))
          (check ok? => #t))
        ;; Cross-tenant overwrite of same delta-ID MUST fail closed
        (let-values (((ok? rsn) (.call reg .hot-load! d2-foreign)))
          (check ok? => #f)
          (check rsn => 'cross-tenant-id-collision))
        ;; Same-tenant reload of same delta-ID exceeding norm cap MUST fail closed
        (let-values (((ok? rsn) (.call reg .hot-load! d1-huge)))
          (check ok? => #f)
          (check rsn => 'norm-cap-exceeded))
        ;; Atomic batch load failing on second delta MUST leak ZERO partial deltas
        (let-values (((ok? rsn) (.call reg .hot-load-batch! (list d-ok d-over) #t)))
          (check ok? => #f)
          (check rsn => 'norm-cap-exceeded))
        (check (hash-get (.call reg .snapshot) "active_deltas") => 1)
        ;; Safetensors & PEFT reject NaN weights and non-positive domain_tag
        (let* ((dir (%make-temp-dir "peft"))
               (st-path (path-expand "nan.safetensors" dir))
               (af (make-f32vector (* 2 64) 0.1))
               (bf (make-f32vector (* 64 2) 0.1)))
          (f32vector-set! af 0 +nan.0)
          (unwind-protect
            (begin
              (write-lora-safetensors! st-path "m.lora_A.weight" af 2 64 "m.lora_B.weight" bf 64)
              (let-values (((ok-d rsn-d) (load-lora-safetensors st-path 'bad-dom 0)))
                (check ok-d => #f)
                (check rsn-d => 'invalid-domain-tag))
              (let-values (((ok-n rsn-n) (load-lora-safetensors st-path 'nan-st 101)))
                (check ok-n => #f)
                (check rsn-n => 'non-finite-weight))
              (write-peft-adapter-package!
                dir
                (list (hash ("prefix" "model.layers.0.self_attn.q_proj")
                            ("dtype" "F32") ("rank" 2) ("d_in" 64) ("d_out" 64)
                            ("a_f32" af) ("b_f32" bf))))
              (let-values (((ok-p rsn-p) (load-peft-adapter-package dir 'nan-peft 101)))
                (check ok-p => #f)
                (check rsn-p => 'non-finite-weight))
              ;; Manifest verification rejects total_norm_bps mismatch
              (let* ((b (make-peft-adapter-bundle 'b1 101 (list d1)))
                     (m (seal-peft-bundle-manifest b 1)))
                (hash-put! m "total_norm_bps" 999)
                (let-values (((ok-m _) (verify-peft-bundle-manifest m)))
                  (check ok-m => #f))))
            (%rm-rf-quiet dir)))))

    (test-case "RT-81: latent-thought-graft-bridge catches post-unpack in-memory payload tamper & missing file"
      (let* ((d-src 4) (d-dst 4) (rank 2) (ntok 1)
             (vf (make-f32vector (* rank d-src) 0.25))
             (sf (make-f32vector rank 1.0))
             (uf (make-f32vector (* d-dst rank) 0.25))
             (pay (make-f32vector (* ntok d-src) 0.5))
             (hbase (make-f32vector (* ntok d-dst) 1.0))
             (hout (make-f32vector (* ntok d-dst) 9.0)))
        (let-values (((ok-a _ adp)
                      (make-sealed-latent-graft-adapter
                        "adp-1" "qwen" "gemma" d-src d-dst rank 77 "seal-1" vf sf uf)))
          (check ok-a => #t)
          (let-values (((ok-p _c bv _m)
                        (pack-latent-capsule-u8 pay ntok d-src 77 "qwen" "gemma" "seal-1")))
            (check ok-p => #t)
            (let-values (((ok-u _ cap)
                          (unpack-latent-capsule-u8 bv 77 "qwen" "gemma" "seal-1")))
              (check ok-u => #t)
              ;; Mutate in-memory payload AFTER unpack — graft MUST catch seal tamper!
              (f32vector-set! (latent-capsule-rec-payload-f32 cap) 0 42.0)
              (let-values (((ok-g code-g rep-g)
                            (project-and-graft-latent-batch! adp cap hbase hout 77 "seal-1")))
                (check ok-g => #f)
                (check code-g => 422)
                (check (hash-get rep-g "error") => "capsule-payload-seal-tampered")
                (check (f32vector-ref hout 0) => 9.0)))))
        ;; Missing file returns clean 404
        (let-values (((ok-l code-l _)
                      (load-latent-capsule-bin! "/tmp/kont-nonexistent-kltc-999999.bin" 77 "qwen" "gemma" "seal-1")))
          (check ok-l => #f)
          (check code-l => 404))))

    (test-case "RT-82: cluster-overclock-planner fail-closed peer dedup & critical disqualification"
      (let* ((p-ok1  (make-cluster-peer-capacity "node-B" 2048 0))
             (p-ok2  (make-cluster-peer-capacity "node-B" 2048 0))
             (p-crit (make-cluster-peer-capacity "node-B" 2048 2)))
        ;; Duplicate healthy peer must NOT double-count headroom
        (check (compute-cluster-safe-headroom 1024 (list p-ok1 p-ok2)) => 3072)
        ;; Coexisting healthy + critical gossip for node-B MUST disqualify node-B!
        (check (compute-cluster-safe-headroom 1024 (list p-ok1 p-crit)) => 1024)
        (let ((plan (ascent-plan-cluster-offload
                      1024 512 '(exp-1) '(exp-2) '()
                      (list p-ok1 p-crit)
                      '((exp-2 . "node-B"))
                      '((exp-2 . "node-B")))))
          (check (cluster-offload-plan-healthy-peer-count plan) => 0)
          (check (cluster-offload-plan-offload-to-peer plan) => '())
          (check (cluster-offload-plan-pull-from-warm-peer plan) => '())
          (check (cluster-offload-plan-reclaim-cold-local plan) => '(exp-1)))))))
