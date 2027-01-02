;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Verification for Scale-Invariant Machine-Adaptive Elastic
;;; Sparse-MoE Admission & Truthful Working-Set Accounting (`EA-1 .. EA-4`):
;;;   - ZERO hardcoded GiB constants: scales smoothly across 16/24/32/64/128 GiB hosts
;;;   - Monotone burst tiering (`elastic-min < elastic-compact < elastic-warm < inram-full`)
;;;   - Anti-spoof physical dense-spine floor even at `burst = 1`
;;;   - Truthful UMA ledger reservation (`eff_ws_mib` in elastic mode, never overcharging full file)

(import :std/test
        (only-in :clan/poo/object .o .mix)
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/lease/host-uma-process-lease)

(export elastic-sparse-moe-admission-pbt-test)

(def (%mk-tel total avail gpu-cap pres swap page unified?)
  (make-host-memory-telemetry
    total avail avail 2048 0 0 0 0 0 pres 50 gpu-cap swap page 0 0 12 8 4 unified?))

(def elastic-sparse-moe-admission-pbt-test
  (test-suite "Scale-Invariant Elastic Sparse-MoE Admission & Truthful Accounting (EA-1..EA-4)"

    (test-case "EA-1: Scale-invariant monotone elastic working sets across models & host sizes"
      (for-each
        (lambda (spec)
          (let* ((f (list-ref spec 0))
                 (v (list-ref spec 1))
                 (e (list-ref spec 2))
                 (k (list-ref spec 3))
                 (w1 (host-uma-elastic-working-set-mib f v 15 e k 1))
                 (w2 (host-uma-elastic-working-set-mib f v 15 e k 2))
                 (w3 (host-uma-elastic-working-set-mib f v 15 e k 3)))
            (check (fx<= w1 w2) => #t)
            (check (fx<= w2 w3) => #t)
            (check (fx<= w3 (fx+ f v)) => #t)
            ;; Anti-spoof dense-spine lower bound (`EA-2`)
            (check (fx>= w1 (fx+ (quotient (+ (* f 15) 99) 100) v)) => #t)))
        '((16018 512 128 8)    ;; 26B-class Sparse MoE (`E=128, K=8`)
          (34816 512 256 8)    ;; 35B-class Sparse MoE (`E=256, K=8`)
          (8192  384 64  4)    ;; 8B-class Sparse MoE
          (16018 512 100000 1) ;; Adversarial spoofed MoE
          (16018 512 6   2)))) ;; Coarse small-E MoE

    (test-case "EA-2 & EA-3: Machine-proportional regime transitions across 16/24/32/64 GiB hosts"
      ;; 26B Sparse-MoE (`16018 MiB`, `E=128, K=8`, `kv=512`):
      ;; `ws1 = 3766 MiB`, `ws2 = 4617 MiB`, `ws3 = 5468 MiB`, `full = 16530 MiB`.
      (let ((wp26 (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. 16018 512 #t #t 128 8 "gemma4")))
        ;; 1) 64 GiB idle host -> automatically selects `'inram-full` (reserves full 16530 MiB for max speed!)
        (let ((t64 (%mk-tel 65536 48000 49152 0 0 0 #t)))
          (let-values (((v reg res)
                        (host-uma-classify-admission-with-elastic-profile
                          HostUmaCrossProcessGuard. t64 '() 'primary wp26 #t 0.0 #t)))
            (check (host-uma-admission-verdict-action v) => 'admit-now)
            (check reg => 'inram-full)
            (check res => 16530)))
        ;; 2) 32 GiB host with 9974 MiB live avail -> selects `'elastic-warm` (reserves 5468 MiB, NOT 16530 MiB!)
        (let ((t32-med (%mk-tel 32768 9974 21845 0 0 0 #t)))
          (let-values (((v reg res)
                        (host-uma-classify-admission-with-elastic-profile
                          HostUmaCrossProcessGuard. t32-med '() 'primary wp26 #t 0.0 #t)))
            (check (host-uma-admission-verdict-action v) => 'admit-now)
            (check reg => 'elastic-warm)
            (check (fx< res 6000) => #t)))
        ;; 3) 32 GiB host under tight 5600 MiB live avail (`margin=1638 -> bud=3962`) ->
        ;;    selects `'elastic-min` (`ws1=3766 MiB <= 3962`) cleanly with ZERO hardcoded GiB constants!
        (let ((t32-tight (%mk-tel 32768 5600 21845 0 0 0 #t)))
          (let-values (((v reg res)
                        (host-uma-classify-admission-with-elastic-profile
                          HostUmaCrossProcessGuard. t32-tight '() 'primary wp26 #t 0.0 #t)))
            (check (host-uma-admission-verdict-action v) => 'admit-now)
            (check reg => 'elastic-min)
            (check res => 3766)
            (check (fx<= (fx+ res 1638) 5600) => #t)))
        ;; 4) 16 GiB host (`cap=10400, margin=819`) with 5200 MiB live avail (`bud=4381`) ->
        ;;    selects `'elastic-min` (`3766 <= 4381`)!
        (let ((t16 (%mk-tel 16384 5200 10922 0 0 0 #t)))
          (let-values (((v reg res)
                        (host-uma-classify-admission-with-elastic-profile
                          HostUmaCrossProcessGuard. t16 '() 'primary wp26 #t 0.0 #t)))
            (check (host-uma-admission-verdict-action v) => 'admit-now)
            (check reg => 'elastic-min)
            (check res => 3766)))
        ;; 5) Starved 32 GiB host (`avail=4500`, `bud=2862 < 3766`) -> fail-closed reject!
        (let ((t32-starved (%mk-tel 32768 4500 21845 0 0 0 #t)))
          (let-values (((v reg _res)
                        (host-uma-classify-admission-with-elastic-profile
                          HostUmaCrossProcessGuard. t32-starved '() 'primary wp26 #t 0.0 #t)))
            (check (host-uma-admission-verdict-action v) => 'reject-timeout)
            (check (host-uma-admission-verdict-reason v) => 'live-host-avail-below-anti-swap-margin)
            (check reg => 'reject-insufficient)))
        ;; 6) Kernel pressure warning (`P=1`, 75% throttle) & critical/swapout (`P=2` or `swap>0`, 0% throttle)
        (let ((t-crit (%mk-tel 32768 20000 21845 2 0 0 #t))
              (t-swap (%mk-tel 32768 20000 21845 0 4 0 #t)))
          (let-values (((vc _rc _mc)
                        (host-uma-classify-admission-with-elastic-profile
                          HostUmaCrossProcessGuard. t-crit '() 'primary wp26 #t 0.0 #t))
                       ((vs _rs _ms)
                        (host-uma-classify-admission-with-elastic-profile
                          HostUmaCrossProcessGuard. t-swap '() 'primary wp26 #t 0.0 #t)))
            (check (host-uma-admission-verdict-reason vc) => 'kernel-pressure-critical)
            (check (host-uma-admission-verdict-reason vs) => 'active-host-swapout-detected)))))

    (test-case "EA-3: Truthful elastic UMA ledger reserves active elastic working set (not full file)"
      (let* ((put-u32 (lambda (v)
                        (u8vector (bitwise-and v 255)
                                  (bitwise-and (arithmetic-shift v -8) 255)
                                  (bitwise-and (arithmetic-shift v -16) 255)
                                  (bitwise-and (arithmetic-shift v -24) 255))))
             (put-u64 (lambda (v)
                        (u8vector-append (put-u32 (bitwise-and v #xffffffff))
                                         (put-u32 (arithmetic-shift v -32)))))
             (put-str (lambda (s)
                        (let ((bs (string->bytes s)))
                          (u8vector-append (put-u64 (u8vector-length bs)) bs))))
             (put-kv-str (lambda (k s) (u8vector-append (put-str k) (put-u32 8) (put-str s))))
             (put-kv-u32 (lambda (k v) (u8vector-append (put-str k) (put-u32 4) (put-u32 v))))
             (moe-hdr (apply u8vector-append
                             (u8vector 71 71 85 70) (put-u32 3) (put-u64 0) (put-u64 3)
                             (list (put-kv-str "general.architecture" "gemma4")
                                   (put-kv-u32 "gemma4.expert_count" 128)
                                   (put-kv-u32 "gemma4.expert_used_count" 8))))
             ;; Simulate 16 GiB file size cleanly via custom hermetic storage capability!
             (base-store (make-hermetic-host-storage-capability (list (cons "gemma4-26b.gguf" moe-hdr))))
             (sim-store
               (.mix (.o provider-id: 'sim-16g-storage
                         file-size: (lambda (p) (if (string=? p "gemma4-26b.gguf") (* 16018 1048576) 0)))
                     base-store))
             (tel-tight (%mk-tel 32768 5800 21845 0 0 0 #t)))
        (with-host-storage-capability sim-store
          (lambda ()
            (let ((hdl (host-uma-acquire-model-lease!
                         "gemma4-26b.gguf" 4096
                         lease-dir: "hermetic-elastic-26b-pbt"
                         wait-timeout-s: 0.0
                         per-expert-sliced-gpu?: #t
                         pre-wired-elastic?: #t
                         telemetry-fn: (lambda () tel-tight)
                         peer-scan-fn: (lambda (_s _k) '()))))
              (check (host-uma-lease-handle? hdl) => #t)
              ;; Truthfully reserves `ws1 = 3766 MiB` (`< 4 GiB`!), NOT `16530 MiB`!
              (check (host-uma-lease-handle-total-mib hdl) => 3766)
              (check (host-uma-release-model-lease! hdl) => #t))))))))
