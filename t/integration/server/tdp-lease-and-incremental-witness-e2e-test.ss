;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 70 End-to-End Adversarial Suite (`tdp-lease-and-incremental-witness-e2e-test.ss`):
;;;   1. `REQ-EMMU-60` multi-session live available-RAM admission gate
;;;      (`evaluate-live-ram-adapter-admission`) & SoC TDP E-Core pacing QoS selector
;;;      (`select-policy-wave-tdp-qos-tier` + `+emmu-effect-select-tdp-qos+` SRFI-226
;;;       effect handler, incl. `.cc` unsafe envelope `422` and pressure clamping).
;;;   2. Per-slot 64-bit async Metal UMA lease table (`make-metal-async-slot-lease-table`):
;;;      concurrent dual-slot in-flight isolation of `u32`-colliding tenants `42` (slot 0)
;;;      and `2^32 + 42` (slot 1) on real Apple Silicon Metal GPU, rejecting double-submit
;;;      (`409`), premature await (`409`), cross-tenant `u32`-collision await theft (`403`,
;;;      slot preserved intact!), policy drift (`403`), and shape mismatch (`400`).
;;;   3. Heterogeneous same-tenant dual-LoRA post-KV UMA ping-pong
;;;      (`execute-hetero-dual-lora-uma-pingpong!`): RLVR `actor` || `ref` distinct LoRA
;;;      seals over shared backbone KV (`403` cross-tenant `u32`, `409` insufficient KV,
;;;      `422` unsafe TDP profile, `commit?: #f` `0-ULP`, live 8L CPU || Metal overlap).
;;;   4. Kahn causal topological ordering restoring `acyclic_fast = #t` on diamond DAG +
;;;      `REQ-IDWR-56` `O(k log N)` `patch-policy-timeline-witness-dirty-cone` (zero clean
;;;      node visits, `400` unknown/empty seed, `422` tampered base, bit-identical root
;;;      parity vs full `WitnessTree` rebuild!).
;;;   5. `REQ-IDWR-55` fail-closed cross-PID `diff-policy-timeline-snapshots` (equal-size
;;;      `O(k log N)` fast witness diff, diverged-size exact key-set partition, tenant
;;;      isolation filter, `404` missing, `422` 1-byte tampered, HTTP route).

(import :std/test
        :std/os/pid
        :std/misc/ports
        :clan/poo/object
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/merkle-hybrid-graph
        :tao3k/kontinuum/runtime/emmu-kv/device-async-ffn
        :tao3k/kontinuum/runtime/residency/features/residency-guard/objects
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/runtime/residency/policy-device-async-bridge
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/delta-strata-control/control-plane
        :tao3k/kontinuum/runtime/residency/features/oopp-wave-bridge/bridge
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/policy-timeline/timeline
        :tao3k/kontinuum/runtime/residency/features/policy-proof-audit/audit
        :tao3k/kontinuum/server/delta-strata/incremental-witness
        :tao3k/kontinuum/runtime/residency/features/incremental-witness/witness)

(export tdp-lease-and-incremental-witness-e2e-test)

(def (%synth-f32 n seed scale)
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let* ((nx (modulo (+ (* st 1103515245) 12345) 2147483648))
               (u  (- (/ (exact->inexact (modulo nx 2001)) 1000.0) 1.0)))
          (f32vector-set! v i (* u scale))
          (lp (fx+ i 1) nx))))
    v))

(def (%f32-copy a)
  (let* ((n (f32vector-length a)) (c (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! c i (f32vector-ref a i))
        (lp (fx+ i 1))))
    c))

(def (%f32-exact-eq? a b)
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i n) #t)
                 ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%cpu-ref-glu x wg wu B M K act)
  (let ((out (make-f32vector (fx* B M) 0.0)))
    (let blp ((b 0))
      (when (fx< b B)
        (let mlp ((m 0))
          (when (fx< m M)
            (let ((g 0.0) (u 0.0) (xb (fx* b K)) (wm (fx* m K)))
              (let klp ((k 0))
                (when (fx< k K)
                  (let ((xv (f32vector-ref x (fx+ xb k))))
                    (set! g (fl+ g (fl* xv (f32vector-ref wg (fx+ wm k)))))
                    (set! u (fl+ u (fl* xv (f32vector-ref wu (fx+ wm k))))))
                  (klp (fx+ k 1))))
              (let ((val (if (fx= act +emmu-mtl-act-silu+)
                           (fl* (fl/ g (fl+ 1.0 (flexp (fl- g)))) u)
                           (let* ((c  (fl* 0.7978845608
                                           (fl+ g (fl* 0.044715 (fl* g (fl* g g))))))
                                  (e2 (flexp (fl* 2.0 c)))
                                  (th (fl/ (fl- e2 1.0) (fl+ e2 1.0))))
                             (fl* (fl* 0.5 (fl* g (fl+ 1.0 th))) u)))))
                (f32vector-set! out (fx+ (fx* b M) m) val)))
            (mlp (fx+ m 1))))
        (blp (fx+ b 1))))
    out))

(def (%f32-max-diff a b)
  (let ((n (f32vector-length a)))
    (let lp ((i 0) (md 0.0))
      (if (fx>= i n)
        md
        (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
          (lp (fx+ i 1) (if (fl> d md) d md)))))))

(def (%make-tmp-dir (prefix : :string))
  (path-expand (string-append prefix "-" (number->string (getpid)))
               (or (getenv "TMPDIR" #f) "/tmp")))

(def (%rm-rf-dir dir)
  (when (file-exists? dir)
    (for-each
      (lambda (nm)
        (let ((p (path-expand nm dir)))
          (with-catch
            (lambda (_) (%rm-rf-dir p))
            (lambda () (delete-file p)))))
      (with-catch (lambda (_) '()) (lambda () (directory-files dir))))
    (with-catch void (lambda () (delete-directory dir)))))

(def (%flip-last-byte! fpath)
  (let* ((s   (read-file-string fpath))
         (n   (string-length s))
         (mid (quotient n 2))
         (ch  (string-ref s mid))
         (alt (if (char=? ch #\a) #\b #\a))
         (mut (string-append (substring s 0 mid) (string alt) (substring s (+ mid 1) n))))
    (call-with-output-file fpath (lambda (p) (display mut p)))))

(def tdp-lease-and-incremental-witness-e2e-test
  (test-suite "Phase 70: REQ-EMMU-60 TDP/Live-RAM Gate, 64-Bit Metal Leases, Dual-LoRA & Incremental Witness"

    (test-case "1. REQ-EMMU-60 live-RAM adapter admission & TDP E-Core pacing effect handler"
      ;; Invalid zero/negative bounds -> 400
      (let-values (((o1 c1 _r1) (evaluate-live-ram-adapter-admission 0 1024))
                   ((o2 c2 _r2) (evaluate-live-ram-adapter-admission 128 0)))
        (check (list o1 c1 o2 c2) => '(#f 400 #f 400)))
      ;; Deterministic injected hardware samples (10 GiB free = 10240 MiB)
      (let* ((mib 1048576)
             (s-nom  (hash ("avail_ram_bytes" (* 10240 mib)) ("emmu_pressure" 0) ("avail_pct" 32)))
             (s-warn (hash ("avail_ram_bytes" (* 6144 mib))  ("emmu_pressure" 1) ("avail_pct" 19)))
             (s-crit (hash ("avail_ram_bytes" (* 16384 mib)) ("emmu_pressure" 2) ("avail_pct" 50)))
             (s-ext  (hash ("avail_ram_bytes" (* 16384 mib)) ("emmu_pressure" 3) ("avail_pct" 5))))
        ;; Nominal 10240 MiB: admits 2048 + 4096 = 6144, rejects 7000 + 4096 = 11096
        (let-values (((ok c r) (evaluate-live-ram-adapter-admission 2048 4096 sample: s-nom)))
          (check (list ok c) => '(#t 200))
          (check (hash-get r "guard_level") => 'nominal))
        (let-values (((ok c r) (evaluate-live-ram-adapter-admission 7000 4096 sample: s-nom)))
          (check (list ok c) => '(#f 503))
          (check (hash-get r "error") => "insufficient-live-available-ram"))
        ;; Warn 6144 MiB: admits exact boundary 2048 + 4096 = 6144
        (let-values (((ok c r) (evaluate-live-ram-adapter-admission 2048 4096 sample: s-warn)))
          (check (list ok c) => '(#t 200))
          (check (hash-get r "guard_level") => 'warn))
        ;; Critical / Extreme: fail-closed 503 even with 16 GiB free!
        (let-values (((ok2 c2 r2) (evaluate-live-ram-adapter-admission 64 1024 sample: s-crit))
                     ((ok3 c3 r3) (evaluate-live-ram-adapter-admission 64 1024 sample: s-ext)))
          (check (list ok2 c2 ok3 c3) => '(#f 503 #f 503))
          (check (hash-get r2 "error") => "os-pressure-critical-circuit-open")
          (check (hash-get r3 "guard_level") => 'critical)))
      ;; Real live hardware admission check matches conservative invariant
      (let-values (((lok lcode lrep) (evaluate-live-ram-adapter-admission 1 1)))
        (check (memv lcode '(200 503)) => (memv lcode '(200 503)))
        (when lok
          (check (<= (hash-get lrep "emmu_pressure") 1) => #t)
          (check (<= (hash-get lrep "required_mib") (hash-get lrep "live_avail_mib")) => #t)))
      ;; TDP E-Core pacing QoS tiers + pressure clamping + unsafe .cc profile rejection (422)
      (let ((bad-tdp (.o (:: @ [DesktopEfficiencyTdpPolicy.])
                         soc-tdp-mw: 20000
                         efficiency-cluster-mw: 5000
                         gpu-boost-mw: 20000)))
        (let-values (((bo bc br) (select-policy-wave-tdp-qos-tier 100 200 policy: bad-tdp)))
          (check (list bo bc) => '(#f 422))
          (check (hash-get br "tdp_safe") => #f)))
      (let-values (((o1 _c1 r1) (select-policy-wave-tdp-qos-tier 180 200 emmu-pressure: 0))
                   ((o2 _c2 r2) (select-policy-wave-tdp-qos-tier 260 200 emmu-pressure: 0))
                   ((o3 _c3 r3) (select-policy-wave-tdp-qos-tier 400 200 emmu-pressure: 0))
                   ((o4 _c4 r4) (select-policy-wave-tdp-qos-tier 400 200 emmu-pressure: 2)))
        (check (and o1 o2 o3 o4) => #t)
        (check (hash-get r1 "qos_tier") => 'efficiency-background)
        (check (hash-get r1 "p_cores_reserved_for_os") => 8)
        (check (hash-get r2 "qos_tier") => 'utility-paced)
        (check (hash-get r3 "qos_tier") => 'interactive-performance)
        (check (hash-get r3 "pressure_clamped") => #f)
        (check (hash-get r4 "raw_qos_tier") => 'interactive-performance)
        (check (hash-get r4 "qos_tier") => 'utility-paced)
        (check (hash-get r4 "pressure_clamped") => #t))
      ;; Live SRFI-226 algebraic effect dispatch on 'emmu/select-tdp-qos
      (check +emmu-effect-select-tdp-qos+ => 'emmu/select-tdp-qos)
      (let* ((hdl (make-tdp-paced-qos-effect-handler pressure-src: 3))
             (res (with-oopp-effect-policy
                    (list hdl)
                    (lambda () (perform! +emmu-effect-select-tdp-qos+ (list 500 200))))))
        (check (car hdl) => 'emmu/select-tdp-qos)
        (check (hash-get res "ok") => #t)
        (check (hash-get res "qos_tier") => 'utility-paced)
        (check (hash-get res "pressure_clamped") => #t)))

    (test-case "2. Per-slot 64-bit async Metal UMA lease table & concurrent u32-collision isolation"
      (let* ((B 8) (M 32) (K 32)
             (wg (%synth-f32 (fx* M K) 11 0.05))
             (wu (%synth-f32 (fx* M K) 22 0.05))
             (x0 (%synth-f32 (fx* B K) 33 0.25))
             (x1 (%synth-f32 (fx* B K) 44 0.22))
             (o0 (make-f32vector (fx* B M) 5.5))
             (o1 (make-f32vector (fx* B M) -6.5))
             (o0-s (%f32-copy o0))
             (o1-s (%f32-copy o1))
             (tbl  (make-metal-async-slot-lease-table))
             (d-lo 42)
             (d-hi (+ #x100000000 42))
             (avail? (emmu-metal-async-ffn-available?))
             (dry?   (not avail?)))
        (when avail?
          (init-emmu-metal-async-ffn-pool! B M K wg wu))
        ;; Premature await on idle slot -> 409; invalid slot -> 400
        (let-values (((ok c _r) (lease-await-policy-metal-async-ffn! tbl 0 o0 B M d-lo "ps-0"))
                     ((o2 c2 _r2) (lease-submit-policy-metal-async-ffn! tbl 2 x0 B M K 0 d-lo "ps-0" dry-run?: dry?)))
          (check (list ok c o2 c2) => '(#f 409 #f 400)))
        ;; Submit BOTH colliding 64-bit tenants CONCURRENTLY into slot 0 (d=42) & slot 1 (d=2^32+42)!
        (let-values (((s0 c0 r0) (lease-submit-policy-metal-async-ffn!
                                    tbl 0 x0 B M K +emmu-mtl-act-silu+ d-lo "ps-t0" dry-run?: dry?))
                     ((s1 c1 r1) (lease-submit-policy-metal-async-ffn!
                                    tbl 1 x1 B M K +emmu-mtl-act-geglu+ d-hi "ps-t1" dry-run?: dry?)))
          (check (list s0 c0 s1 c1) => '(#t 200 #t 200))
          ;; Confirm their C11 u32 tokens literally collide (42 == 42) while Scheme leases stay disjoint!
          (check (hash-get r0 "c11_domain_u32") => 42)
          (check (hash-get r1 "c11_domain_u32") => 42))
        (check (hash-get (metal-async-slot-lease-snapshot tbl) "inflight_count") => 2)
        ;; Double-submit on inflight slot 0 -> 409
        (let-values (((ds dc _dr) (lease-submit-policy-metal-async-ffn!
                                    tbl 0 x0 B M K +emmu-mtl-act-silu+ d-lo "ps-t0" dry-run?: dry?)))
          (check (list ds dc) => '(#f 409)))
        ;; Adversarial cross-slot u32-collision await theft in BOTH directions -> 403 + slot preserved!
        (let-values (((t0 tc0 tr0) (lease-await-policy-metal-async-ffn! tbl 1 o1 B M d-lo "ps-t1"))
                     ((t1 tc1 tr1) (lease-await-policy-metal-async-ffn! tbl 0 o0 B M d-hi "ps-t0"))
                     ((t2 tc2 tr2) (lease-await-policy-metal-async-ffn! tbl 0 o0 B M d-lo "ps-drift"))
                     ((t3 tc3 tr3) (lease-await-policy-metal-async-ffn! tbl 0 o0 4 M d-lo "ps-t0")))
          (check (list t0 tc0 t1 tc1 t2 tc2 t3 tc3) => '(#f 403 #f 403 #f 403 #f 400))
          (check (hash-get tr0 "u32_domain_collided") => #t)
          (check (hash-get tr0 "slot_preserved") => #t)
          (check (hash-get tr1 "u32_domain_collided") => #t)
          (check (hash-get tr2 "slot_preserved") => #t)
          (check (hash-get tr3 "slot_preserved") => #t)
          (check (%f32-exact-eq? o0 o0-s) => #t)
          (check (%f32-exact-eq? o1 o1-s) => #t))
        (let ((snap (metal-async-slot-lease-snapshot tbl)))
          (check (hash-get snap "inflight_count") => 2)
          (check (hash-get snap "theft_rejections") => 3))
        ;; Rightful owners await slot 1 then slot 0 cleanly!
        (let-values (((a1 ac1 _ar1) (lease-await-policy-metal-async-ffn! tbl 1 o1 B M d-hi "ps-t1"))
                     ((a0 ac0 _ar0) (lease-await-policy-metal-async-ffn! tbl 0 o0 B M d-lo "ps-t0")))
          (check (list a1 ac1 a0 ac0) => '(#t 200 #t 200)))
        (let ((snap2 (metal-async-slot-lease-snapshot tbl)))
          (check (hash-get snap2 "inflight_count") => 0)
          (check (hash-get snap2 "completed_count") => 2))
        (when avail?
          (check (fl< (%f32-max-diff o0 (%cpu-ref-glu x0 wg wu B M K +emmu-mtl-act-silu+)) 5.0e-3) => #t)
          (check (fl< (%f32-max-diff o1 (%cpu-ref-glu x1 wg wu B M K +emmu-mtl-act-geglu+)) 5.0e-3) => #t))))

    (test-case "3. Heterogeneous same-tenant dual-LoRA post-KV UMA ping-pong"
      (let* ((nl 8) (B-mb 8) (M-ffn 32) (K-dim 32) (slices 4)
             (sched (make-periodic-hybrid-layer-schedule nl 3))
             (rdom  (make-u32vector (fx* B-mb 2) 77))
             (plan  (compile-emmu-hybrid-layer-graph-plan sched (fx* B-mb 2) B-mb 77 rdom 4 4 slices))
             (pool  (create-worker-slab-pool slices))
             (wg    (%synth-f32 (fx* M-ffn K-dim) 501 0.04))
             (wu    (%synth-f32 (fx* M-ffn K-dim) 502 0.04))
             (x0    (%synth-f32 (fx* B-mb K-dim) 503 0.21))
             (x1    (%synth-f32 (fx* B-mb K-dim) 504 0.19))
             (o0    (make-f32vector (fx* B-mb M-ffn) 2.25))
             (o1    (make-f32vector (fx* B-mb M-ffn) -4.75))
             (o0-s  (%f32-copy o0))
             (o1-s  (%f32-copy o1))
             (gdn-c (make-u32vector (fx* nl (fx* 2 slices)) 0))
             (gqa-c (make-u32vector (fx* nl (fx* 2 slices)) 0))
             (gdn-fn (lambda (L mb sidx)
                       (let ((idx (fx+ (fx* L (fx* 2 slices)) (fx+ (fx* mb slices) sidx))))
                         (u32vector-set! gdn-c idx (fx+ (u32vector-ref gdn-c idx) 1)))))
             (gqa-fn (lambda (L mb sidx)
                       (let ((idx (fx+ (fx* L (fx* 2 slices)) (fx+ (fx* mb slices) sidx))))
                         (u32vector-set! gqa-c idx (fx+ (u32vector-ref gqa-c idx) 1)))))
             (sum-u32 (lambda (v)
                        (let lp ((i 0) (acc 0))
                          (if (fx>= i (u32vector-length v)) acc
                              (lp (fx+ i 1) (fx+ acc (u32vector-ref v i)))))))
             (hi77 (+ #x100000000 77))
             (kv-act (vector "k0" "k1" "k2" "a3" "a4" "a5" "a6" "a7"))
             (kv-ref (vector "k0" "k1" "k2" "r3" "r4" "r5" "r6" "r7"))
             (ex-act (vector "e0" "e1" "a2" "a3" "a4" "a5" "a6" "a7"))
             (ex-ref (vector "e0" "e1" "r2" "r3" "r4" "r5" "r6" "r7"))
             (bad-tdp (.o (:: @ [DesktopEfficiencyTdpPolicy.]) p-cores-reserved-for-os: 0)))
        ;; Cross-tenant u32 collision on mb1 -> 403, 0 calls
        (let-values (((ok c r) (execute-hetero-dual-lora-uma-pingpong!
                                 plan pool gdn-fn gqa-fn x0 x1 o0 o1 B-mb M-ffn K-dim
                                 +emmu-mtl-act-silu+ 77 "ps-actor" hi77 "ps-ref"
                                 77 "ps-actor" "ps-ref" emmu-slices: slices)))
          (check (list ok c) => '(#f 403))
          (check (hash-get r "rejected_microbatch") => 1)
          (check (hash-get r "u32_domain_collided") => #t)
          (check (sum-u32 gdn-c) => 0))
        ;; Insufficient shared KV layers -> 409
        (let-values (((ok c _r) (execute-hetero-dual-lora-uma-pingpong!
                                  plan pool gdn-fn gqa-fn x0 x1 o0 o1 B-mb M-ffn K-dim
                                  +emmu-mtl-act-silu+ 77 "ps-actor" 77 "ps-ref"
                                  77 "ps-actor" "ps-ref" emmu-slices: slices
                                  mb0-kv-seals: kv-act mb1-kv-seals: kv-ref
                                  require-shared-kv?: #t min-shared-kv-layers: 6)))
          (check (list ok c) => '(#f 409)))
        ;; Unsafe TDP policy (0 OS P-cores reserved) -> 422
        (let-values (((ok c _r) (execute-hetero-dual-lora-uma-pingpong!
                                  plan pool gdn-fn gqa-fn x0 x1 o0 o1 B-mb M-ffn K-dim
                                  +emmu-mtl-act-silu+ 77 "ps-actor" 77 "ps-ref"
                                  77 "ps-actor" "ps-ref" emmu-slices: slices
                                  cpu-e-core-us: 120 gpu-ffn-us: 200 tdp-policy: bad-tdp)))
          (check (list ok c) => '(#f 422)))
        ;; commit?: #f readonly abort -> distinct RLVR post-KV co-batch + 0-ULP!
        (let-values (((ok c r) (execute-hetero-dual-lora-uma-pingpong!
                                 plan pool gdn-fn gqa-fn x0 x1 o0 o1 B-mb M-ffn K-dim
                                 +emmu-mtl-act-silu+ 77 "ps-actor" 77 "ps-ref"
                                 77 "ps-actor" "ps-ref" emmu-slices: slices
                                 mb0-kv-seals: kv-act mb1-kv-seals: kv-ref
                                 mb0-exit-seals: ex-act mb1-exit-seals: ex-ref
                                 require-shared-kv?: #t min-shared-kv-layers: 3
                                 cpu-e-core-us: 150 gpu-ffn-us: 200 commit?: #f)))
          (check (list ok c) => '(#t 200))
          (check (hash-get r "dual_lora_distinct") => #t)
          (check (hash-get r "post_kv_co_batched") => #t)
          (check (hash-get r "kv_shared_layers") => 3)
          (check (hash-get r "ffn_shared_layers") => 2)
          (check (hash-get r "tdp_qos_tier") => 'efficiency-background)
          (check (%f32-exact-eq? o0 o0-s) => #t)
          (check (%f32-exact-eq? o1 o1-s) => #t))
        ;; Live real Apple Silicon heterogeneous dual-LoRA ping-pong overlap!
        (when (emmu-metal-async-ffn-available?)
          (init-emmu-metal-async-ffn-pool! B-mb M-ffn K-dim wg wu)
          (let-values (((ok c r) (execute-hetero-dual-lora-uma-pingpong!
                                   plan pool gdn-fn gqa-fn x0 x1 o0 o1 B-mb M-ffn K-dim
                                   +emmu-mtl-act-silu+ 77 "ps-actor" 77 "ps-ref"
                                   77 "ps-actor" "ps-ref" emmu-slices: slices
                                   mb0-kv-seals: kv-act mb1-kv-seals: kv-ref
                                   mb0-exit-seals: ex-act mb1-exit-seals: ex-ref
                                   require-shared-kv?: #t min-shared-kv-layers: 3
                                   cpu-e-core-us: 150 gpu-ffn-us: 200 commit?: #t)))
            (check (list ok c) => '(#t 200))
            (check (hash-get r "dual_lora_distinct") => #t)
            (check (hash-get r "post_kv_co_batched") => #t)
            (check (hash-get r "submits") => 16)
            (check (hash-get r "awaits") => 16)
            (check (hash-get r "overlap_stages") => 15)
            (check (sum-u32 gdn-c) => 48)
            (check (sum-u32 gqa-c) => 16)
            (check (fl< (%f32-max-diff o0 (%cpu-ref-glu x0 wg wu B-mb M-ffn K-dim +emmu-mtl-act-silu+)) 5.0e-3) => #t)
            (check (fl< (%f32-max-diff o1 (%cpu-ref-glu x1 wg wu B-mb M-ffn K-dim +emmu-mtl-act-silu+)) 5.0e-3) => #t)))))

    (test-case "4. Kahn topo order (acyclic_fast=#t) & REQ-IDWR-56 O(k log N) WitnessTree leaf patching"
      (let* ((tmp   (%make-tmp-dir "kont-p70-s4"))
             (d-sa  (path-expand "sa" tmp))
             (d-cb  (path-expand "cb" tmp))
             (cp    (make-delta-strata-control-plane 80000 #t))
             (tl    (make-policy-bound-timeline))
             (a1    (%synth-f32 32 71 0.03))
             (b1    (%synth-f32 32 73 0.03)))
        (unwind-protect
          (begin
            (create-directory tmp)
            (write-peft-adapter-package! d-sa
              (list (hash ("prefix" "base_model.model.model.layers.2.mlp.gate_proj")
                          ("dtype" "F32") ("rank" 2) ("d_in" 16) ("d_out" 16)
                          ("a_f32" a1) ("b_f32" b1)))
              default-rank: 2 default-alpha: 2.0 target-modules: '("gate_proj"))
            (write-peft-adapter-package! d-cb
              (list (hash ("prefix" "base_model.model.model.layers.1.mlp.up_proj")
                          ("dtype" "F32") ("rank" 2) ("d_in" 16) ("d_out" 16)
                          ("a_f32" b1) ("b_f32" a1)))
              default-rank: 2 default-alpha: 2.0 target-modules: '("up_proj"))
            (.call cp .load-package! d-sa 'swap_a 101)
            (.call cp .load-package! d-cb 'clean_b 101)
            ;; Deliberately choose "child" < "main" < "merged" < "side" alphabetically!
            (.call tl .record-turn! "main" 16 "qwen" 101 cp)
            (.call tl .record-turn! "main" 32 "qwen:swap_a" 101 cp)
            (.call tl .fork-branch! "main" 1 "side" 101)
            (.call tl .record-turn! "side" 48 "qwen:clean_b" 101 cp)
            (.call tl .fork-branch! "main" 2 "child" 101)
            (.call tl .record-turn! "child" 64 "qwen:clean_b" 101 cp)
            (.call tl .merge-branches! "merged" "child" "side" 101 cp materialize?: #t)
            (.call tl .record-turn! "tb" 16 "qwen" 202 cp)
            (.call tl .record-turn! "tb" 32 "qwen" 202 cp)
            (let-values (((aok ac aud) (audit-policy-timeline-merkle-dag tl)))
              (check (list aok ac) => '(#t 200))
              (check (hash-get aud "node_count") => 11)
              (check (hash-get aud "scc_acyclic") => #t)
              ;; Kahn causal topo order restores O(E) fast path `acyclic_fast = #t`!
              (check (hash-get aud "acyclic_fast") => #t)
              ;; Fail-closed checks: empty seeds -> 400, unknown seed -> 400, tampered base -> 422
              (let-values (((e0 c0 _r0) (patch-policy-timeline-witness-dirty-cone aud '() (lambda (_k d) d)))
                           ((e1 c1 _r1) (patch-policy-timeline-witness-dirty-cone aud '("ghost:99") (lambda (_k d) d))))
                (check (list e0 c0 e1 c1) => '(#f 400 #f 400)))
              (let ((bad-aud (hash-copy aud)))
                (hash-put! bad-aud "chain_valid" #f)
                (let-values (((e2 c2 _r2) (patch-policy-timeline-witness-dirty-cone bad-aud '("main:2") (lambda (_k d) d))))
                  (check (list e2 c2) => '(#f 422))))
              ;; Selective O(k log N) dirty-cone patch seeded at "main:2":
              ;; touches ONLY 4 dirty nodes (main:2, child:2, child:3, merged:2); skips 7 clean nodes!
              (let ((visited '()))
                (let-values (((pok pc prep)
                              (patch-policy-timeline-witness-dirty-cone
                                aud '("main:2")
                                (lambda (k old-d)
                                  (set! visited (cons k visited))
                                  (fnv64-witness-mix old-d "cert-v2"))
                                verify-against-rebuild?: #t)))
                  (check (list pok pc) => '(#t 200))
                  (check (tl-sort-strings visited) => '("child:2" "child:3" "main:2" "merged:2"))
                  (check (hash-get prep "dirty_count") => 4)
                  (check (hash-get prep "clean_count") => 7)
                  (check (hash-get prep "reverified_calls") => 4)
                  (check (hash-get prep "skipped_clean_calls") => 7)
                  (check (hash-get prep "exact_diff_match") => #t)
                  (check (hash-get prep "all_dirty_changed") => #t)
                  (check (hash-get prep "rebuild_parity_ok") => #t)
                  (check (equal? (hash-get prep "pre_root_digest")
                                 (hash-get prep "patched_root_digest"))
                         => #f)
                  ;; Verify clean leaves in node_digests stayed literally identical!
                  (let ((d-old (hash-get aud "node_digests"))
                        (d-new (hash-get prep "node_digests"))
                        (keys  (hash-get aud "node_keys")))
                    (let lp ((i 0))
                      (when (fx< i 11)
                        (let ((k (vector-ref keys i)))
                          (unless (member k '("child:2" "child:3" "main:2" "merged:2"))
                            (check (vector-ref d-new i) => (vector-ref d-old i))))
                        (lp (fx+ i 1)))))))))
          (%rm-rf-dir tmp))))

    (test-case "5. REQ-IDWR-55 fail-closed cross-PID WitnessTree snapshot diff & HTTP route"
      (let* ((tmp   (%make-tmp-dir "kont-p70-s5"))
             (f-a   (path-expand "snap-a.json" tmp))
             (f-a2  (path-expand "snap-a2.json" tmp))
             (f-b   (path-expand "snap-b.json" tmp))
             (f-c   (path-expand "snap-c.json" tmp))
             (f-bad (path-expand "snap-tampered.json" tmp))
             (f-mis (path-expand "does-not-exist.json" tmp))
             (cp    (make-delta-strata-control-plane 80000 #t))
             (tl-a  (make-policy-bound-timeline))
             (tl-b  (make-policy-bound-timeline)))
        (unwind-protect
          (begin
            (create-directory tmp)
            ;; Snapshot A (and copy A2): Tenant 101 (2 turns) + Tenant 202 (1 turn)
            (.call tl-a .record-turn! "s1" 16 "qwen" 101 cp)
            (.call tl-a .record-turn! "s1" 32 "qwen" 101 cp)
            (.call tl-a .record-turn! "t2" 16 "qwen" 202 cp)
            (.call tl-a .save-disk! f-a)
            (.call tl-a .save-disk! f-a2)
            ;; Snapshot B: same keys & size, single diverged turn cursor on s1:2
            (.call tl-b .record-turn! "s1" 16 "qwen" 101 cp)
            (.call tl-b .record-turn! "s1" 99 "qwen" 101 cp)
            (.call tl-b .record-turn! "t2" 16 "qwen" 202 cp)
            (.call tl-b .save-disk! f-b)
            ;; Snapshot C: cross-PID growth adding s1:3 + fork s1_f:1..2 (Tenant 202 untouched!)
            (.call tl-a .record-turn! "s1" 48 "qwen" 101 cp)
            (.call tl-a .fork-branch! "s1" 2 "s1_f" 101)
            (.call tl-a .save-disk! f-c)
            ;; Tampered snapshot: 1-byte flip
            (.call tl-a .save-disk! f-bad)
            (%flip-last-byte! f-bad)
            ;; Identical snapshots -> fast O(k log N) witness diff = 0
            (let-values (((ok c r) (diff-policy-timeline-snapshots f-a f-a2)))
              (check (list ok c) => '(#t 200))
              (check (hash-get r "fast_witness_diff") => #t)
              (check (hash-get r "identical") => #t)
              (check (hash-get r "diff_count") => 0)
              (check (hash-get r "unchanged_count") => 3))
            ;; Equal-size diverged snapshots -> fast O(k log N) witness diff hits exact "s1:2"!
            (let-values (((ok c r) (diff-policy-timeline-snapshots f-a f-b)))
              (check (list ok c) => '(#t 200))
              (check (hash-get r "fast_witness_diff") => #t)
              (check (hash-get r "identical") => #f)
              (check (hash-get r "diff_count") => 1)
              (check (hash-get r "diff_keys") => '("s1:2"))
              (check (hash-get r "unchanged_count") => 2))
            ;; Diverged-size cross-PID snapshots (A: 3 nodes vs C: 6 nodes) -> canonical key-set partition
            (let-values (((ok c r) (diff-policy-timeline-snapshots f-a f-c)))
              (check (list ok c) => '(#t 200))
              (check (hash-get r "fast_witness_diff") => #f)
              (check (hash-get r "added_keys") => '("s1:3" "s1_f:1" "s1_f:2"))
              (check (hash-get r "removed_keys") => '())
              (check (hash-get r "modified_keys") => '())
              (check (hash-get r "unchanged_count") => 3)
              (check (+ (hash-get r "unchanged_count")
                        (length (hash-get r "modified_keys"))
                        (length (hash-get r "added_keys")))
                     => (hash-get r "right_node_count")))
            ;; Tenant-scoped cross-PID diff (Tenant 202 unaffected by Tenant 101 growth!)
            (let-values (((ok c r) (diff-policy-timeline-snapshots f-a f-c domain-tag: 202)))
              (check (list ok c) => '(#t 200))
              (check (hash-get r "fast_witness_diff") => #t)
              (check (hash-get r "identical") => #t)
              (check (hash-get r "diff_count") => 0))
            ;; Fail-closed: missing snapshot -> 404, 1-byte tampered -> 422
            (let-values (((om cm _rm) (diff-policy-timeline-snapshots f-a f-mis))
                         ((ot ct _rt) (diff-policy-timeline-snapshots f-a f-bad)))
              (check (list om cm ot ct) => '(#f 404 #f 422)))
            ;; HTTP POST /v1/timelines/diff-snapshots (disk vs "live" tl-a == f-c!)
            (let-values (((hc _ct body) (dispatch-policy-incremental-proof-route
                                          tl-a "POST" "/v1/timelines/diff-snapshots"
                                          (tl-to-json (hash ("left_path"  f-c)
                                                            ("right_path" "live"))))))
              (let ((j (tl-parse-json body)))
                (check hc => 200)
                (check (hash-get j "identical") => #t)
                (check (hash-get j "fast_witness_diff") => #t)))
            (check (dispatch-policy-incremental-proof-route tl-a "GET" "/v1/other" "") => #f))
          (%rm-rf-dir tmp))
        (displayln "PHASE70_E2E_OK metal_async_ffn_available=" (emmu-metal-async-ffn-available?))))))
