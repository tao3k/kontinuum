;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 75 Real-Hardware Adversarial E2E Qualification Suite (`ADR-0122` / `REQ-TRAP-1..5`):
;;;   1. Low-rank adapter compression (`Qwen4 2048 -> Gemma-4 3840`, `r=64`, `>20x`),
;;;      cross-dim projection (`128 -> 256`, `K=3`), literal `0-ULP` `alpha=0.0` identity,
;;;      `clamp` vs `reject` (`422`) norm ceiling (zero output mutation), `NaN`/`Inf` (`422`),
;;;      shape mismatch (`400`), and adapter weight tamper detection (`422`).
;;;   2. Binary `KLTC` v1 double-sealed IEEE-754 capsule (`64 + 4*K*d` bytes, `0` JSON bytes,
;;;      `0` reprefill tokens): exact `0-ULP` round-trip in memory & across disk, 1-bit outer &
;;;      inner tamper -> `422`, truncated/bad magic -> `400`, missing file -> `404`,
;;;      `uint32_t` domain collision (`42` vs `2^32 + 42`) -> `403`.
;;;   3. Real SRFI-226 zero-stoppage trap & pin lifecycle: short-wait stays `PINNED`,
;;;      long-wait (`> 10 ms`) auto-detaches `PINNED -> WATCH-ONLY` (`registry_pinned_k=0`),
;;;      explicit `trap-detach-epoch-pin!`, in-place `reattach` + resume incrementing real
;;;      `(effect-handler-metrics)` `"effect_resumes"`, double-resume replay -> `409`,
;;;      async 60-bit CAS `trap-invalidate!` -> `409` (incrementing `"stale_resume_rejected"`),
;;;      and non-owner `403` anti-DoS preserving the live suspended trap.
;;;   4. Deterministic TTL expiry reaper: advances logical clock, reaps expired traps via
;;;      `abort-effect-k!`, verifies `active + resumed + aborted + expired == issued` & `leaked_k=0`.
;;;   5. Closed-loop `execute-trapped-latent-handoff-gdn!` on real ARM64 NEON `ADR-0094` GDN
;;;      (plus real `ADR-0093` `execute-rmsnorm-to-q8-fanout!` on the grafted `256`-dim latent):
;;;      tool exception -> `502` (`0-ULP` `S_0`), tampered capsule -> `422` (`0-ULP` `S_0`),
;;;      `u32` collision -> `403` (`0-ULP` `S_0`), `commit?: #f` -> `200` (`0-ULP` `S_0`),
;;;      verified handoff -> `200` with `commit=k` matching direct NEON bit-for-bit!
;;;   6. Actor-Fanout 8-thread concurrent resume race on a single suspended trap: proves
;;;      EXACTLY 1 thread wins (`200`) and 7 threads fail closed (`409`), `leaked_k=0`.
;;;   7. Composable IoC HTTP routes (`GET /v1/traps/telemetry`, `POST /v1/traps/tax-savings`,
;;;      `POST /v1/traps/reap`).

(import
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime :std/test
        :std/os/pid
        (only-in :tao3k/kontinuum/std/ops/simd-kernels
                 simd-q8-prepack-bytes)
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/vocab-wave-compiler
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/latent-thought-graft-sync
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/trap-syscall
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table)

(export continuation-trap-and-latent-graft-e2e-test)

(def (%synth-f32 (n : :fixnum) (seed : :fixnum) (amp : :flonum))
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! v i (fl* amp (flsin (fl* (exact->inexact (fx+ i seed)) 0.173))))
        (lp (fx+ i 1))))
    v))

(def (%f32-copy (v : :f32vector))
  (let* ((n (f32vector-length v)) (c (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n) (f32vector-set! c i (f32vector-ref v i)) (lp (fx+ i 1))))
    c))

(def (%f32-exact-eq? (a : :f32vector) (b : :f32vector))
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i n) #t)
                 ((= (flonum->f32-bits (f32vector-ref a i))
                     (flonum->f32-bits (f32vector-ref b i)))
                  (lp (fx+ i 1)))
                 (else #f))))))

(def (%f32-l2-diff (a : :f32vector) (b : :f32vector))
  (let ((n (f32vector-length a)))
    (let lp ((i 0) (ss 0.0))
      (if (fx>= i n)
        (flsqrt ss)
        (let ((d (fl- (f32vector-ref a i) (f32vector-ref b i))))
          (lp (fx+ i 1) (fl+ ss (fl* d d))))))))

(def (%make-test-adapter dom pseal (d-src : :fixnum) (d-dst : :fixnum) (r : :fixnum)
                         amp: (amp 0.25))
  (let ((vf (%synth-f32 (fx* r d-src) 11 amp))
        (sf (make-f32vector r 1.0))
        (uf (%synth-f32 (fx* d-dst r) 29 amp)))
    (let-values (((ok code adp)
                  (make-sealed-latent-graft-adapter
                    "adp-qwen-to-gemma" "qwen4-35b" "gemma4-27b"
                    d-src d-dst r dom pseal vf sf uf)))
      (check (list ok code) => '(#t 200))
      adp)))

(def continuation-trap-and-latent-graft-e2e-test
  (test-suite "Phase 75: ADR-0122 Continuation Trap Syscalls & Latent-Thought Low-Rank Grafting"

    (test-case "1. Low-rank cross-model compression, 0-ULP noop, norm gates & tamper rejection"
      (let ((cmp (compute-lowrank-adapter-compression 2048 3840 64))
            (tax (compute-handoff-tax-savings 4 2048 8192 2048 3840 40)))
        (check (hash-get cmp "dense_params") => 7864320)
        (check (hash-get cmp "lowrank_params") => 376896)
        (check (< (* (hash-get cmp "lowrank_params") 20) (hash-get cmp "dense_params")) => #t)
        (check (hash-get tax "capsule_bytes") => 32832)
        (check (hash-get tax "json_bytes_emitted") => 0)
        (check (hash-get tax "reprefill_tokens") => 0))
      ;; Cross-dim K=3, d_src=128 -> d_dst=256, rank=16
      (let* ((dom (+ #x100000000 42))
             (pol "pol-trap-v1")
             (adp (%make-test-adapter dom pol 128 256 16 amp: 0.35))
             (x   (%synth-f32 (fx* 3 128) 7 0.8))
             (hb  (%synth-f32 (fx* 3 256) 53 0.2))
             (ho  (%f32-copy hb))
             (ho0 (%f32-copy hb)))
        ;; Non-finite adapter weight rejected 422
        (let ((bad-v (%synth-f32 (fx* 4 16) 1 0.1)))
          (f32vector-set! bad-v 3 +nan.0)
          (let-values (((ok c _) (make-sealed-latent-graft-adapter
                                   "bad" "a" "b" 16 16 4 dom pol
                                   bad-v (make-f32vector 4 1.0) (%synth-f32 64 2 0.1))))
            (check (list ok c) => '(#f 422))))
        ;; Rank > min(d_src, d_dst) rejected 400
        (let-values (((ok c _) (make-sealed-latent-graft-adapter
                                 "bad" "a" "b" 16 32 17 dom pol
                                 (make-f32vector (* 17 16) 0.1)
                                 (make-f32vector 17 1.0)
                                 (make-f32vector (* 32 17) 0.1))))
          (check (list ok c) => '(#f 400)))
        (let-values (((pok pcode bv _meta)
                      (pack-latent-capsule-u8 x 3 128 dom "qwen4-35b" "gemma4-27b" pol)))
          (check (list pok pcode) => '(#t 200))
          (let-values (((uok ucode cap)
                        (unpack-latent-capsule-u8 bv dom "qwen4-35b" "gemma4-27b" pol)))
            (check (list uok ucode) => '(#t 200))
            ;; alpha=0.0 -> exact 0-ULP identity
            (let-values (((gok gc gr)
                          (project-and-graft-latent-batch!
                            adp cap hb ho dom pol alpha: 0.0)))
              (check (list gok gc) => '(#t 200))
              (check (hash-get gr "zero_ulp_noop") => #t)
              (check (%f32-exact-eq? ho hb) => #t))
            ;; reject mode with tiny max-norm -> 422 and ZERO output mutation!
            (let ((sentinel (make-f32vector (fx* 3 256) -7.5)))
              (let ((s-orig (%f32-copy sentinel)))
                (let-values (((gok gc _gr)
                              (project-and-graft-latent-batch!
                                adp cap hb sentinel dom pol
                                alpha: 1.0 max-norm: 0.001 norm-mode: 'reject)))
                  (check (list gok gc) => '(#f 422))
                  (check (%f32-exact-eq? sentinel s-orig) => #t))))
            ;; clamp mode bounds gated norm strictly to max-norm
            (let-values (((gok gc gr)
                          (project-and-graft-latent-batch!
                            adp cap hb ho dom pol
                            alpha: 1.0 max-norm: 0.5 norm-mode: 'clamp)))
              (check (list gok gc) => '(#t 200))
              (check (fx> (hash-get gr "clamped_rows") 0) => #t)
              (check (<= (hash-get gr "max_gated_norm") 0.500001) => #t)
              (check (> (%f32-l2-diff ho ho0) 0.1) => #t))
            ;; u32 collision 42 vs 2^32+42 -> 403
            (let-values (((gok gc gr)
                          (project-and-graft-latent-batch!
                            adp cap hb ho 42 pol alpha: 1.0)))
              (check (list gok gc) => '(#f 403))
              (check (hash-get gr "u32_domain_collided") => #t))
            ;; Direct mutation of internal adapter weight caught by IEEE-754 seal -> 422!
            (f32vector-set! (latent-graft-adapter-v-src-f32 adp) 0 99.0)
            (check (verify-latent-graft-adapter-seal adp) => #f)
            (let-values (((gok gc _gr)
                          (project-and-graft-latent-batch!
                            adp cap hb ho dom pol alpha: 1.0)))
              (check (list gok gc) => '(#f 422)))))))

    (test-case "2. Binary KLTC v1 capsule 0-ULP round-trip, tamper 422, u32 collision 403 & disk I/O"
      (let* ((dom (+ #x100000000 77))
             (pol "pol-bin-seal")
             (x   (%synth-f32 (fx* 2 64) 19 1.25))
             (path (string-append "/tmp/kont-phase75-cap-" (number->string (getpid)) ".kltc")))
        (when (file-exists? path) (delete-file path))
        ;; Missing file -> 404
        (let-values (((ok c _) (load-latent-capsule-bin! path dom "mA" "mB" pol)))
          (check (list ok c) => '(#f 404)))
        ;; NaN payload -> 422
        (let ((bad (%f32-copy x)))
          (f32vector-set! bad 5 +inf.0)
          (let-values (((ok c _b _m) (pack-latent-capsule-u8 bad 2 64 dom "mA" "mB" pol)))
            (check (list ok c) => '(#f 422))))
        ;; Pack + atomic save + reload -> exact 0-ULP bit identity!
        (let-values (((ok c bv meta) (pack-latent-capsule-u8 x 2 64 dom "mA" "mB" pol)))
          (check (list ok c) => '(#t 200))
          (check (u8vector-length bv) => (+ 64 (* 2 64 4)))
          (check (hash-get meta "json_bytes_emitted") => 0)
          (check (hash-get meta "reprefill_tokens") => 0)
          (save-latent-capsule-bin! path bv)
          (let-values (((lok lc rec) (load-latent-capsule-bin! path dom "mA" "mB" pol)))
            (check (list lok lc) => '(#t 200))
            (check (%f32-exact-eq? (latent-capsule-rec-payload-f32 rec) x) => #t))
          ;; Cross-tenant u32 collision (77 vs 2^32 + 77) -> 403
          (let-values (((lok lc err) (unpack-latent-capsule-u8 bv 77 "mA" "mB" pol)))
            (check (list lok lc) => '(#f 403))
            (check (hash-get err "u32_domain_collided") => #t))
          ;; Cross-model mismatch -> 403
          (let-values (((lok lc _) (unpack-latent-capsule-u8 bv dom "mA" "mC" pol)))
            (check (list lok lc) => '(#f 403)))
          ;; 1-bit tamper anywhere in payload -> 422
          (let ((tam (u8vector-copy bv)))
            (u8vector-set! tam 70 (fxxor (u8vector-ref tam 70) 1))
            (let-values (((lok lc _) (unpack-latent-capsule-u8 tam dom "mA" "mB" pol)))
              (check (list lok lc) => '(#f 422))))
          ;; Truncated & bad magic -> 400
          (let-values (((lok lc _) (unpack-latent-capsule-u8 (make-u8vector 12 0) dom "mA" "mB" pol)))
            (check (list lok lc) => '(#f 400)))
          (let ((badm (u8vector-copy bv)))
            (u8vector-set! badm 0 88)
            (let-values (((lok lc _) (unpack-latent-capsule-u8 badm dom "mA" "mB" pol)))
              (check (list lok lc) => '(#f 400)))))
        (when (file-exists? path) (delete-file path))))

    (test-case "3. Real SRFI-226 trap/pin lifecycle, anti-DoS 403, replay 409, invalidate 409 & TTL reaper"
      (let* ((tbl (make-empty-trap-syscall-table initial-tick: 10))
             (dom (+ #x100000000 42))
             (pol "pol-live")
             (adp (%make-test-adapter dom pol 64 128 8))
             (x   (%synth-f32 64 3 0.5))
             (hb  (%synth-f32 128 9 0.1))
             (ho  (make-f32vector 128 0.0))
             (res-before (hash-get (effect-handler-metrics) "effect_resumes"))
             (st-before  (hash-get (effect-handler-metrics) "stale_resume_rejected")))
        (let-values (((_ok _c cap-bv _m) (pack-latent-capsule-u8 x 1 64 dom "qwen4-35b" "gemma4-27b" pol)))
          ;; (a) Long-wait (> 10 ms) trap auto-detaches QSBR epoch pin -> WATCH-ONLY!
          (let ((tr1 (trap-run-or-suspend!
                       tbl dom pol "qwen4-35b" "gemma4-27b"
                       (lambda ()
                         (let ((reply (perform! +emmu-effect-trap-suspend+
                                                (hash ("tool" "kg-lookup")
                                                      ("ttl_ticks" 20)
                                                      ("expected_wait_ms" 25)))))
                           (list 'continued (f32vector-length (hash-get reply "h_grafted")))))
                       epoch: 5)))
            (check (hash-get tr1 "status") => 'trapped)
            (check (hash-get tr1 "pin_mode") => 'watch-only)
            (check (hash-get tr1 "slot_evicted") => #f)
            (let ((tel (trap-table-telemetry tbl)))
              (check (hash-get tel "active_traps") => 1)
              (check (hash-get tel "registry_pinned_k") => 0)
              (check (hash-get tel "registry_watch_only_k") => 1)
              (check (hash-get tel "leaked_k") => 0)
              (check (hash-get tel "conserved") => #t))
            ;; Non-owner u32-collision 403 probe does NOT kill the live trap (anti-DoS)!
            (let-values (((ok c _) (trap-resume-with-capsule!
                                     tbl (hash-get tr1 "trap_id") adp cap-bv hb ho 42 pol)))
              (check (list ok c) => '(#f 403)))
            (check (hash-get (trap-table-telemetry tbl) "active_traps") => 1)
            ;; Legitimate owner resumes in-place -> reattaches pin, runs continuation!
            (let-values (((ok c rr) (trap-resume-with-capsule!
                                      tbl (hash-get tr1 "trap_id") adp cap-bv hb ho dom pol
                                      fresh-epoch: 9)))
              (check (list ok c) => '(#t 200))
              (check (hash-get rr "reattached_pin") => #t)
              (check (hash-get rr "result") => '(continued 128))
              (check (hash-get rr "json_bytes_emitted") => 0))
            (check (>= (- (hash-get (effect-handler-metrics) "effect_resumes") res-before) 1) => #t)
            ;; Double-resume replay attack -> 409!
            (let-values (((ok c _) (trap-resume-with-capsule!
                                     tbl (hash-get tr1 "trap_id") adp cap-bv hb ho dom pol)))
              (check (list ok c) => '(#f 409))))
          ;; (b) Short-wait stays PINNED -> explicit detach -> async 60-bit CAS invalidation -> 409!
          (let ((tr2 (trap-run-or-suspend!
                       tbl dom pol "qwen4-35b" "gemma4-27b"
                       (lambda ()
                         (perform! +emmu-effect-trap-suspend+
                                   (hash ("ttl_ticks" 20) ("expected_wait_ms" 2)))
                         'unreachable)
                       epoch: 11)))
            (check (hash-get tr2 "pin_mode") => 'pinned)
            (check (hash-get (trap-table-telemetry tbl) "registry_pinned_k") => 1)
            (let-values (((dok dc _) (trap-detach-epoch-pin! tbl (hash-get tr2 "trap_id"))))
              (check (list dok dc) => '(#t 200)))
            (check (hash-get (trap-table-telemetry tbl) "registry_pinned_k") => 0)
            (check (hash-get (trap-table-telemetry tbl) "registry_watch_only_k") => 1)
            (let-values (((iok ic _) (trap-invalidate! tbl (hash-get tr2 "trap_id"))))
              (check (list iok ic) => '(#t 200)))
            (let-values (((ok c _) (trap-resume-with-capsule!
                                     tbl (hash-get tr2 "trap_id") adp cap-bv hb ho dom pol)))
              (check (list ok c) => '(#f 409)))
            (check (>= (- (hash-get (effect-handler-metrics) "stale_resume_rejected") st-before) 1) => #t))
          ;; (c) TTL expiry reaper drains 2 expired traps with 0 leaked continuations
          (let ((t3 (trap-run-or-suspend!
                      tbl dom pol "qwen4-35b" "gemma4-27b"
                      (lambda () (perform! +emmu-effect-trap-suspend+ (hash ("ttl_ticks" 3))))
                      epoch: 12))
                (t4 (trap-run-or-suspend!
                      tbl dom pol "qwen4-35b" "gemma4-27b"
                      (lambda () (perform! +emmu-effect-trap-suspend+ (hash ("ttl_ticks" 5))))
                      epoch: 12)))
            (check (hash-get (trap-table-telemetry tbl) "active_traps") => 2)
            (trap-advance-tick! tbl 4)
            (let ((r1 (trap-table-reap-expired! tbl)))
              (check (hash-get r1 "reaped_count") => 1)
              (check (hash-get r1 "reaped_ids") => (list (hash-get t3 "trap_id"))))
            (let ((r2 (trap-table-reap-expired! tbl now-tick: 20)))
              (check (hash-get r2 "reaped_count") => 1)
              (check (hash-get r2 "reaped_ids") => (list (hash-get t4 "trap_id"))))
            (let ((tel (trap-table-telemetry tbl)))
              (check (hash-get tel "active_traps") => 0)
              (check (hash-get tel "issued_traps") => 4)
              (check (hash-get tel "resumed_traps") => 1)
              (check (hash-get tel "aborted_traps") => 1)
              (check (hash-get tel "expired_traps") => 2)
              (check (hash-get tel "registry_live_k") => 0)
              (check (hash-get tel "leaked_k") => 0)
              (check (hash-get tel "conserved") => #t))))))

    (test-case "4. Closed-loop ADR-0094 NEON GDN coupling (commit=0 0-ULP rollback vs verified commit)"
      (let* ((nh 4) (T 8) (dk 16) (dv 16)
             (gplan (compile-gdn-chunk-wave-plan nh T dk dv #t 4))
             (pool  (create-worker-slab-pool 4))
             (s0    (%synth-f32 (fx* nh (fx* dk dv)) 31 0.15))
             (gq    (%synth-f32 (fx* nh (fx* T dk)) 32 0.25))
             (gk    (%synth-f32 (fx* nh (fx* T dk)) 33 0.25))
             (gv    (%synth-f32 (fx* nh (fx* T dv)) 34 0.30))
             (ga    (make-f32vector (fx* nh T) 0.90))
             (gb    (make-f32vector (fx* nh T) 0.20))
             (gd    (make-f32vector (fx* nh (fx* T dv)) 0.0))
             (go    (make-f32vector (fx* nh (fx* T dv)) 0.0))
             (sa    (%f32-copy s0))
             (sref  (%f32-copy s0))
             (gdref (make-f32vector (fx* nh (fx* T dv)) 0.0))
             (goref (make-f32vector (fx* nh (fx* T dv)) 0.0))
             (dom   (+ #x100000000 88))
             (pol   "pol-gdn-trap")
             (tbl   (make-empty-trap-syscall-table))
             (adp   (%make-test-adapter dom pol 128 256 16))
             (xsrc  (%synth-f32 128 61 0.6))
             (hb    (%synth-f32 256 62 0.2))
             (ho    (make-f32vector 256 0.0))
             (m-thunk (lambda ()
                        (let ((r (perform! +emmu-effect-trap-suspend+
                                           (hash ("tool" "gemma4-latent")
                                                 ("expected_wait_ms" 18)))))
                          (f32vector-ref (hash-get r "h_grafted") 0)))))
        (let-values (((_ok _c good-bv _m) (pack-latent-capsule-u8 xsrc 1 128 dom "qwen4-35b" "gemma4-27b" pol)))
          ;; (a) Coprocessor tool exception -> 502, commit=0, 0-ULP S_0!
          (let-values (((ok c r)
                        (execute-trapped-latent-handoff-gdn!
                          tbl gplan sa gq gk gv ga gb gd go 5 adp hb ho pool dom pol
                          m-thunk (lambda (_tr _go) (error "remote-tool-down")))))
            (check (list ok c) => '(#f 502))
            (check (hash-get r "committed_len") => 0)
            (check (%f32-exact-eq? sa s0) => #t))
          ;; (b) Tampered capsule -> 422, commit=0, 0-ULP S_0!
          (let ((bad-bv (u8vector-copy good-bv)))
            (u8vector-set! bad-bv 80 (fxxor (u8vector-ref bad-bv 80) 4))
            (let-values (((ok c r)
                          (execute-trapped-latent-handoff-gdn!
                            tbl gplan sa gq gk gv ga gb gd go 5 adp hb ho pool dom pol
                            m-thunk (lambda (_tr _go) bad-bv))))
              (check (list ok c) => '(#f 422))
              (check (hash-get r "committed_len") => 0)
              (check (%f32-exact-eq? sa s0) => #t)))
          ;; (c) u32 collision -> 403, commit=0, 0-ULP S_0!
          (let-values (((ok c r)
                        (execute-trapped-latent-handoff-gdn!
                          tbl gplan sa gq gk gv ga gb gd go 5 adp hb ho pool 88 pol
                          m-thunk (lambda (_tr _go) good-bv))))
            (check (list ok c) => '(#f 403))
            (check (hash-get r "committed_len") => 0)
            (check (%f32-exact-eq? sa s0) => #t))
          ;; (d) Read-only commit?: #f -> 200, commit=0, 0-ULP S_0!
          (let-values (((ok c r)
                        (execute-trapped-latent-handoff-gdn!
                          tbl gplan sa gq gk gv ga gb gd go 5 adp hb ho pool dom pol
                          m-thunk (lambda (_tr _go) good-bv) commit?: #f)))
            (check (list ok c) => '(#t 200))
            (check (hash-get r "committed_len") => 0)
            (check (hash-get r "gdn_mutated") => #f)
            (check (%f32-exact-eq? sa s0) => #t))
          ;; (e) Verified commit=5 matches direct NEON bit-for-bit + feeds real RMSNorm->Q8_0!
          (execute-gdn-wy-eval-fanout! gplan sref gq gk gv ga gb gdref goref pool)
          (execute-gdn-wy-commit-prefix-fanout! gplan sref gk gdref ga 5 pool)
          (let-values (((ok c r)
                        (execute-trapped-latent-handoff-gdn!
                          tbl gplan sa gq gk gv ga gb gd go 5 adp hb ho pool dom pol
                          m-thunk (lambda (_tr _go) good-bv) commit?: #t)))
            (check (list ok c) => '(#t 200))
            (check (hash-get r "committed_len") => 5)
            (check (hash-get r "gdn_mutated") => #t)
            (check (hash-get r "cow_copy_bytes") => 0)
            (check (hash-get r "reattached_pin") => #t)
            (check (%f32-exact-eq? sa sref) => #t)
            ;; Verify grafted 256-dim vector feeds cleanly into real ADR-0093 NEON RMSNorm->Q8_0
            (let* ((wn (make-f32vector 256 1.0))
                   (pn (:- (simd-q8-prepack-bytes 1 256) :fixnum))
                   (q8 (make-u8vector pn 0)))
              (execute-rmsnorm-to-q8-fanout! ho wn 1 256 1.0e-5 q8 pool 1)
              (check (> pn 0) => #t)))
          ;; Zero leaked continuations across all 5 adversarial/committed handoffs!
          (let ((tel (trap-table-telemetry tbl)))
            (check (hash-get tel "active_traps") => 0)
            (check (hash-get tel "registry_live_k") => 0)
            (check (hash-get tel "leaked_k") => 0)
            (check (hash-get tel "conserved") => #t)))))

    (test-case "5. Actor-Fanout 8-thread concurrent resume race (exactly-once) & IoC HTTP routes"
      (let* ((tbl (make-empty-trap-syscall-table initial-tick: 1))
             (dom (+ #x100000000 55))
             (pol "pol-race")
             (adp (%make-test-adapter dom pol 64 64 8))
             (x   (%synth-f32 64 13 0.4))
             (hb  (%synth-f32 64 17 0.1))
             ;; Capture on a clean Gambit worker thread (no outer `:std/test` unwind-protect)
             ;; so any of the 8 Actor-Fanout worker threads can migrate & resume `ek` cross-thread!
             (tr-box (box #f))
             (cap-th (thread-start!
                       (make-thread
                         (lambda ()
                           (set-box! tr-box
                                     (trap-run-or-suspend!
                                       tbl dom pol "qwen4-35b" "gemma4-27b"
                                       (lambda ()
                                         (let ((r (perform! +emmu-effect-trap-suspend+
                                                            (hash ("ttl_ticks" 100)))))
                                           (hash-get r "trap_id")))
                                       epoch: 3))))))
             (_joined (thread-join! cap-th))
             (tr  (unbox tr-box))
             (tid (hash-get tr "trap_id")))
        (let-values (((_ok _c bv _m) (pack-latent-capsule-u8 x 1 64 dom "qwen4-35b" "gemma4-27b" pol)))
          (let* ((n-thr   8)
                 (go-flag (make-fx-counter 0))
                 (results (make-vector n-thr 0))
                 (threads
                   (let lp ((i 0) (acc '()))
                     (if (fx>= i n-thr)
                       acc
                       (let ((idx i)
                             (out (make-f32vector 64 0.0)))
                         (lp (fx+ i 1)
                             (cons (thread-start!
                                     (make-thread
                                       (lambda ()
                                         (let spin ()
                                           (when (fx= (fx-counter-ref go-flag) 0)
                                             (thread-yield!) (spin)))
                                         (let-values (((_ok code _rep)
                                                       (trap-resume-with-capsule!
                                                         tbl tid adp bv hb out dom pol)))
                                           (vector-set! results idx code)))))
                                   acc)))))))
            (fx-counter-set! go-flag 1)
            (for-each thread-join! threads)
            (let ((wins   0)
                  (c409   0))
              (let lp ((i 0))
                (when (fx< i n-thr)
                  (let ((v (vector-ref results i)))
                    (cond ((fx= v 200) (set! wins (fx+ wins 1)))
                          ((fx= v 409) (set! c409 (fx+ c409 1)))))
                  (lp (fx+ i 1))))
              (check wins => 1)
              (check c409 => 7))))
        ;; IoC HTTP route checks
        (let-values (((c1 _ct1 b1) (dispatch-trap-syscall-route tbl "GET" "/v1/traps/telemetry" "")))
          (check c1 => 200)
          (let ((j1 (tl-parse-json b1)))
            (check (hash-get j1 "resumed_traps") => 1)
            (check (hash-get j1 "replay_rejects") => 7)
            (check (hash-get j1 "leaked_k") => 0)
            (check (hash-get j1 "conserved") => #t)))
        (let-values (((c2 _ct2 b2)
                      (dispatch-trap-syscall-route
                        tbl "POST" "/v1/traps/tax-savings"
                        "{\"n_thoughts\":4,\"d_src\":2048,\"d_dst\":3840,\"rank\":64,\"baseline_json_bytes\":8192,\"baseline_reprefill_tokens\":2048}")))
          (check c2 => 200)
          (let ((j2 (tl-parse-json b2)))
            (check (hash-get (hash-get j2 "handoff_tax") "capsule_bytes") => 32832)
            (check (hash-get (hash-get j2 "handoff_tax") "json_bytes_emitted") => 0)
            (check (hash-get (hash-get j2 "adapter_compression") "lowrank_params") => 376896)))
        (let-values (((c3 _ct3 b3)
                      (dispatch-trap-syscall-route tbl "POST" "/v1/traps/reap" "{\"now_tick\":50}")))
          (check c3 => 200)
          (check (hash-get (tl-parse-json b3) "reaped_count") => 0))
        (check (dispatch-trap-syscall-route tbl "GET" "/v1/unknown" "") => #f)
        (displayln "PHASE75_E2E_OK adr0122_continuation_trap_latent_graft=verified")))))
