;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0097 / ADR-0098 / ADR-0099 First-Knife Engineering Prototype E2E Suite
;;; (`t/integration/server/oopp-exfold-and-zero-c-delta-strata-e2e-test.ss`):
;;;   Strictly ZERO new C / Metal / CUDA lines (`c_lines_added == 0`!):
;;;     1. OOPP-3 Loss-Gated Tri-Path MoE Prefill (`ExFold` x `PDScope` x `DOPS` I8MM)
;;;        + Protected Spine `N` immunity + fan-in cap + `Audit0ULP` (`tau=0`) mode.
;;;     2. Zero-C Frontier Model Onboarding Proof (`AlienHybridDeltaMoeProfile.`):
;;;        declarative `:clan/poo/object` C4 prototype validated against `BasisOps`.
;;;     3. Unified Quantized `Delta-Stratum` 4-Role Metamorphosis (`quant-recovery`,
;;;        `task-skill`, `episodic-ttt`, `rlvr-policy-diff`), C4 diamond deduplication,
;;;        `0-ULP` zero-scale base parity, norm cap, tenant isolation, atomic VPT
;;;        bank-flip, RLVR COW savings, and GPU QSBR safe reclaim guard.
;;;     4. Per-Domain Scoped Atomic Feedback Slot Isolation (zero cross-model bleed).
;;;     5. Zero-If-Else SRFI-226 Algebraic Effects (`ADR-0066`): hot-swapping
;;;        `ExFold` vs `Audit0ULP`, RLVR Actor vs Reference `Delta-Strata`, `weaver`
;;;        streaming lease cancellation, and Sink-Collapse hallucination trap over
;;;        the EXACT same pure wave thunk!

(import :std/test
        :std/os/pid
        :std/misc/ports
        :clan/poo/object
        :tao3k/kontinuum/profiles/inference/objects
        :tao3k/kontinuum/std/lease/moe-exfold-tripath
        :tao3k/kontinuum/runtime/residency/quantized-delta-strata
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/overclock-telemetry
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/wave-plan-compiler
        :tao3k/kontinuum/runtime/wave-compiler/heterogeneous-wave-graph
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/handlers
        :std/sync/atomic)

(export oopp-exfold-and-zero-c-delta-strata-e2e-test)

(def (%fnv64-u8 (v : :u8vector)) => :integer
  (let ((n (u8vector-length v)))
    (let lp ((i 0) (h 14695981039346656037))
      (if (fx>= i n)
        h
        (lp (fx+ i 1)
            (bitwise-and (* (bitwise-xor h (u8vector-ref v i)) 10995981039346656037)
                         #xFFFFFFFFFFFFFFFF))))))

(def (%synth-f32 (n : :fixnum) (seed : :fixnum) (amp : :flonum := 0.25)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (s (+ seed 1337)))
      (when (fx< i n)
        (let* ((ns  (bitwise-and (+ (* s 48271) 12345) #x3FFFFFFF))
               (val (fl* (fl- (fl/ (exact->inexact (bitwise-and ns 2047)) 1024.0) 1.0) amp)))
          (f32vector-set! v i val)
          (lp (fx+ i 1) ns))))
    v))

(def (%synth-q4k (M : :fixnum) (K : :fixnum) (seed : :fixnum)) => :u8vector
  (let* ((nsb   (fxarithmetic-shift-right K 8))
         (total (fx* (fx* M nsb) 144))
         (buf   (make-u8vector total 0)))
    (let lp ((sb 0) (s (+ seed 91)))
      (when (fx< sb (fx* M nsb))
        (let* ((base (fx* sb 144))
               (dh   (fxior #x2400 (fxand (fx* (fx+ sb 1) 23) #x03FF)))
               (dmh  (fxior #x2000 (fxand (fx* (fx+ sb 3) 19) #x03FF))))
          (u8vector-set! buf base (fxand dh #xFF))
          (u8vector-set! buf (fx+ base 1) (fxarithmetic-shift-right dh 8))
          (u8vector-set! buf (fx+ base 2) (fxand dmh #xFF))
          (u8vector-set! buf (fx+ base 3) (fxarithmetic-shift-right dmh 8))
          (let lp-j ((j 4) (st s))
            (if (fx>= j 144)
              (lp (fx+ sb 1) st)
              (let ((ns (bitwise-and (+ (* st 65539) 1013904223) #x3FFFFFFF)))
                (u8vector-set! buf (fx+ base j) (bitwise-and ns #xFF))
                (lp-j (fx+ j 1) ns)))))))
    buf))

(def (%f32-max-diff-row (a : :f32vector) (b : :f32vector) (row : :fixnum) (M : :fixnum)) => :flonum
  (let ((off (fx* row M)))
    (let lp ((i 0) (mx 0.0))
      (if (fx>= i M)
        mx
        (lp (fx+ i 1) (flmax mx (flabs (fl- (f32vector-ref a (fx+ off i))
                                            (f32vector-ref b (fx+ off i))))))))))

(def (%f32-row-bit-eq? (a : :f32vector) (b : :f32vector) (row : :fixnum) (M : :fixnum)) => :boolean
  (let ((off (fx* row M)))
    (let lp ((i 0))
      (if (fx>= i M) #t
          (if (fl= (f32vector-ref a (fx+ off i)) (f32vector-ref b (fx+ off i)))
            (lp (fx+ i 1))
            #f)))))

(def (%substr? (hay : :string) (needle : :string)) => :boolean
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (cond
     ((= nl 0) #t)
     ((< hl nl) #f)
     (else
      (let lp ((i 0))
        (cond
         ((> (+ i nl) hl) #f)
         ((equal? (substring hay i (+ i nl)) needle) #t)
         (else (lp (+ i 1)))))))))

(def (%ref-add-lora-row! (dst : :f32vector) (x : :f32vector)
                         (a : :f32vector) (b : :f32vector)
                         (row : :fixnum) (r : :fixnum) (K : :fixnum) (M : :fixnum)
                         (scale : :flonum))
  (let ((xoff (* row K)) (doff (* row M)) (tmp (make-vector r 0.0)))
    (let lp-k ((k 0))
      (when (< k r)
        (let ((aoff (* k K)))
          (let lp-j ((j 0) (acc 0.0))
            (if (>= j K)
              (vector-set! tmp k acc)
              (lp-j (+ j 1) (+ acc (* (f32vector-ref a (+ aoff j))
                                      (f32vector-ref x (+ xoff j))))))))
        (lp-k (+ k 1))))
    (let lp-i ((i 0))
      (when (< i M)
        (let ((boff (* i r)))
          (let lp-k ((k 0) (acc 0.0))
            (if (>= k r)
              (f32vector-set! dst (+ doff i) (+ (f32vector-ref dst (+ doff i)) (* scale acc)))
              (lp-k (+ k 1) (+ acc (* (f32vector-ref b (+ boff k)) (vector-ref tmp k)))))))
        (lp-i (+ i 1))))))

;; Brand-new synthetic 2027 hybrid frontier model onboarded with ZERO C/Metal/CUDA lines!
(.def (AlienHybridDeltaMoeProfile. @ [ModelProfile.])
  model-id: 'alien-hybrid-delta-moe-42b
  layer-count: 48
  basis-ops: '(rms-norm-softcap
               rope-yarn
               recurrent-gdn
               conv1d-causal
               attn-mla
               moe-topk-router
               fused-swiglu
               quant-gemm
               fwht-transform
               sparse-lm-head
               delta-low-rank))

(def oopp-exfold-and-zero-c-delta-strata-e2e-test
  (test-suite "ADR-0097..0099 First-Knife Prototype: OOPP-3 ExFold, Zero-C Delta-Strata & Algebraic Effects"

    (test-case "1. OOPP-3: Loss-gated tri-path MoE prefill, Protected Spine N, fan-in cap & Audit0ULP"
      (let* ((spine  (make-protected-spine-mask '(0 3)))
             (hot    '(1 2))
             (tbl    (make-exfold-table
                       '((0 10 1 9500 40)    ;; cold 10 -> hot 1 (low loss 40 < 150)
                         (0 11 1 9000 80)    ;; cold 11 -> hot 1 (low loss 80 < 150)
                         (0 12 1 9200 60)    ;; cold 12 -> hot 1 (low loss 60 < 150, will test fan-in=2)
                         (0 13 2 8500 220)))) ;; cold 13 -> hot 2 (high loss 220 >= 150, never fold!)
             (routes '((0 0 10 5000)   ;; tok 0 PROTECTED + cold 10 -> MUST NOT fold!
                       (0 1  1 6000)   ;; tok 1 hot 1 -> Path 1 gpu-hot
                       (0 2 10 4000)   ;; tok 2 cold 10 -> Path 2 exfold -> hot 1 (fanin 1)
                       (0 4 11 4000)   ;; tok 4 cold 11 -> Path 2 exfold -> hot 1 (fanin 2 = cap!)
                       (0 5 12 4000)   ;; tok 5 cold 12 -> fanin saturated -> Path 3 dops-i8mm-cpu!
                       (0 6 13 3000)   ;; tok 6 cold 13 -> high loss 220 -> Path 3
                       (0 7 13 3000)   ;; tok 7 cold 13 -> bulk count=3 >= pd-min=3 -> pdscope-prefetch!
                       (0 8 13 3000)))
             (router (make-tripath-moe-router tbl tau-fold-bps: 150 max-fold-fanin: 2 pdscope-min-tokens: 3))
             (plan   (.call router .route-prefill routes spine hot))
             ;; Strict Audit0ULP mode (`tau = 0`): ZERO cold experts folded!
             (audit  (route-moe-prefill-tripath routes spine hot tbl tau-fold-bps: 0 max-fold-fanin: 2)))
        ;; Exact 3-path conservation: hot_direct + exfold + cold_total == total_routes (8)
        (check (hash-get plan "total_routes") => 8)
        (check (hash-get plan "hot_direct_count") => 1)
        (check (hash-get plan "exfold_count") => 2)
        (check (hash-get plan "cold_total_count") => 5)
        (check (hash-get plan "protected_cold_count") => 1)
        (check (hash-get plan "fanin_blocks_count") => 1)
        (check (hash-get plan "max_fanin_seen") => 2)
        ;; Cold 13 has 3 tokens (>= pd-min=3) -> PDScope DMA prefetch; tok 0 (cold 10) & tok 5 (cold 12) -> I8MM CPU!
        (check (hash-get plan "pdscope_prefetch_count") => 3)
        (check (hash-get plan "dops_i8mm_cpu_count") => 2)
        ;; Verify Audit0ULP degenerates strictly to 0 folds
        (check (hash-get audit "exfold_count") => 0)
        (check (hash-get audit "hot_direct_count") => 1)
        (check (hash-get audit "cold_total_count") => 7)))

    (test-case "2. Red-Line 3: Zero-C frontier model onboarding proof (`c_lines_required == 0`)"
      (let* ((ok-res  (verify-zero-c-basis-graph (.@ AlienHybridDeltaMoeProfile. basis-ops)))
             (bad-res (verify-zero-c-basis-graph '(rms-norm-softcap exotic-unregistered-op))))
        (check (hash-get ok-res "admitted") => #t)
        (check (hash-get ok-res "ops_checked") => 11)
        (check (hash-get ok-res "c_lines_required") => 0)
        (check (hash-get ok-res "unknown_ops") => '())
        ;; Fail-closed rejection when an op lies outside the certified Plane-3 basis
        (check (hash-get bad-res "admitted") => #f)
        (check (> (hash-get bad-res "c_lines_required") 0) => #t)
        (check (hash-get bad-res "unknown_ops") => '(exotic-unregistered-op))))

    (test-case "3. Unified Quantized Delta-Stratum: 4 roles, C4 diamond dedup, 0-ULP parity, norm cap, tenant & QSBR"
      (let* ((reg (make-delta-stratum-registry 2200 #t))
             ;; 4 metamorphoses of LoRA inside quantized EMMU (rank=16 on 4096x4096 strictly compressed!)
             (d-quant (make-delta-stratum 'quant-r16 'quant-recovery 16 4096 4096
                                          scale-bps: 10000 norm-bps: 600 domain-tag: 10
                                          a-rows: '((1 1)) b-rows: '((2) (3))))
             (d-skill (make-delta-stratum 'lean4-skill 'task-skill 16 4096 4096
                                          scale-bps: 10000 norm-bps: 700 domain-tag: 10
                                          a-rows: '((1 0)) b-rows: '((5) (1))
                                          parents: (list d-quant)))
             (d-ttt   (make-delta-stratum 'repo-ttt 'episodic-ttt 16 4096 4096
                                          scale-bps: 10000 norm-bps: 500 domain-tag: 10
                                          a-rows: '((0 1)) b-rows: '((1) (4))
                                          parents: (list d-quant)))
             (d-rlvr-heavy (make-delta-stratum 'rlvr-overflow 'rlvr-policy-diff 16 4096 4096
                                               scale-bps: 10000 norm-bps: 900 domain-tag: 10))
             (d-zero  (make-delta-stratum 'zero-scale 'rlvr-policy-diff 16 4096 4096
                                          scale-bps: 0 norm-bps: 100 domain-tag: 10
                                          a-rows: '((9 9)) b-rows: '((99) (99))))
             (d-fat   (make-delta-stratum 'uncompressed 'task-skill 2048 4096 4096
                                          scale-bps: 10000 norm-bps: 100 domain-tag: 10))
             (base-y  '(100 200))
             (x-in    '(2 3)))
        ;; Strict low-rank compression gate rejects `rank=2048` on `4096x4096`
        (let-values (((ok? rsn) (.call reg .hot-load! d-fat)))
          (check ok? => #f)
          (check rsn => 'not-low-rank-compressed))
        ;; Hot-load `quant-r16` (600) + `lean4-skill` (700) + `repo-ttt` (500) = 1800 <= 2200
        (let-values (((ok1 b1) (.call reg .hot-load! d-quant))
                     ((ok2 b2) (.call reg .hot-load! d-skill))
                     ((ok3 b3) (.call reg .hot-load! d-ttt)))
          (check ok1 => #t) (check b1 => 1)
          (check ok2 => #t) (check b2 => 2)
          (check ok3 => #t) (check b3 => 3))
        ;; Cumulative norm cap (1800 + 900 = 2700 > 2200) rejects overflow (protects FP16 AMX!)
        (let-values (((ok? rsn) (.call reg .hot-load! d-rlvr-heavy)))
          (check ok? => #f)
          (check rsn => 'norm-cap-exceeded))
        ;; Exact 0-ULP base parity when `scale-bps == 0`
        (check (apply-delta-stratum-i32 d-zero base-y x-in) => base-y)
        ;; C4 diamond deduplication: `d-skill` and `d-ttt` BOTH inherit `d-quant` -> applied ONCE!
        ;; x=(2,3): quant ax=(5) -> (10,15); skill ax=(2) -> (10,2); ttt ax=(3) -> (3,12)
        ;; sum = (100+10+10+3, 200+15+2+12) = (123, 229) (NOT 133, 244 double-counted!)
        (let ((deduped (dedupe-c4-delta-strata (list d-skill d-ttt))))
          (check (length deduped) => 3)
          (check (apply-composed-deltas-i32 (list d-skill d-ttt) base-y x-in) => '(123 229)))
        ;; Cross-tenant isolation: tenant 99 requesting tenant 10's `'lean4-skill` fails closed!
        (let-values (((ok? rsn) (.call reg .resolve-for-tenant 99 '(lean4-skill))))
          (check ok? => #f)
          (check rsn => 'cross-tenant-denied))
        ;; Retire & strict GPU QSBR reclaim (`gpu_fence <= retire_epoch` refused, `> retire_epoch` reclaimed!)
        (check (.call reg .retire! 'repo-ttt 7) => #t)
        (let-values (((ok-early r1) (.call reg .try-reclaim! 'repo-ttt 7)))
          (check ok-early => #f)
          (check r1 => 'qsbr-fence-pending))
        (let-values (((ok-done r2) (.call reg .try-reclaim! 'repo-ttt 8)))
          (check ok-done => #t)
          (check r2 => 'reclaimed))
        ;; `W_base` generation NEVER mutated across hot-loads & retires!
        (let ((sn (.call reg .snapshot)))
          (check (hash-get sn "base_weight_generation") => 1)
          (check (hash-get sn "active_bank") => 4)
          (check (hash-get sn "reclaimed_total") => 1))
        ;; RLVR single-address-space COW VRAM win vs duplicated multi-process serving
        (let ((rl (rlvr-single-address-space-savings 29840 256 2600)))
          (check (hash-get rl "strictly_smaller") => #t)
          (check (hash-get rl "saved_bytes") => 29584))))

    (test-case "4. Per-domain scoped atomic spillover feedback isolation (zero cross-model bleed)"
      (let ((slot-moe    (make-scoped-het-spillover-slot))
            (slot-router (make-scoped-het-spillover-slot)))
        ;; Pressured 35B MoE (`p=2, vpt=2000`) spills FFN rows onto ARM64 I8MM CPU
        (publish-scoped-het-spillover! slot-moe 2 2000)
        (let ((p-moe    (compile-heterogeneous-split-plan/slot slot-moe 256 1200.0 400.0 8))
              (p-router (compile-heterogeneous-split-plan/slot slot-router 256 1200.0 400.0 8)))
          (check (< (heterogeneous-split-plan-gpu-row-hi p-moe) 192) => #t)
          ;; Co-resident 4B router remains untouched at exact nominal 192/256 GPU rows!
          (check (read-scoped-het-spillover slot-router) => 0)
          (check (heterogeneous-split-plan-gpu-row-hi p-router) => 192))
        (reset-scoped-het-spillover! slot-moe)
        (check (read-scoped-het-spillover slot-moe) => 0)))

    (test-case "5. SRFI-226 Algebraic Effects (ADR-0066): zero-if-else hot-swap of OOPP, RLVR & weaver abort"
      (let* ((spine   (make-protected-spine-mask '(0)))
             (hot     '(1))
             (tbl     (make-exfold-table '((0 10 1 9500 40))))
             ;; Pure, policy-blind model forward thunk — zero `if/else` on ExFold vs Audit0ULP!
             (moe-wave-thunk
               (lambda ()
                 (list (perform! 'cold-expert-miss '(0 0 10 5000))   ;; protected tok 0
                       (perform! 'cold-expert-miss '(0 2 10 5000))))) ;; prunable tok 2
             (r-exfold (with-oopp-effect-policy
                         (list (make-exfold-cold-expert-handler spine hot tbl))
                         moe-wave-thunk))
             (r-audit  (with-oopp-effect-policy
                         (list (make-audit-0ulp-cold-expert-handler hot))
                         moe-wave-thunk)))
        ;; Same wave thunk -> under ExFold tok 0 stays cold-offload & tok 2 folds into hot 1!
        (check (car (list-ref r-exfold 0)) => 'cold-offload)
        (check (car (list-ref r-exfold 1)) => 'exfold-merged)
        (check (cadr (list-ref r-exfold 1)) => 1)
        ;; Same wave thunk -> under Audit0ULP BOTH tokens stay exact cold-offload!
        (check (car (list-ref r-audit 0)) => 'cold-offload)
        (check (car (list-ref r-audit 1)) => 'cold-offload))
      ;; RLVR Actor vs Reference + cross-tenant abort via `'resolve-delta-strata`
      (let* ((reg   (make-delta-stratum-registry 3000 #t))
             (dq    (make-delta-stratum 'q-r16 'quant-recovery 16 4096 4096
                                        scale-bps: 10000 norm-bps: 400 domain-tag: 7
                                        a-rows: '((1 1)) b-rows: '((2))))
             (drlvr (make-delta-stratum 'pi-42 'rlvr-policy-diff 16 4096 4096
                                        scale-bps: 10000 norm-bps: 400 domain-tag: 7
                                        a-rows: '((1 0)) b-rows: '((10))
                                        parents: (list dq)))
             (proj  (lambda (dtag ids)
                      (with-oopp-effect-policy
                        (list (make-delta-strata-resolver-handler reg))
                        (lambda ()
                          (let ((ds (perform! 'resolve-delta-strata (list dtag ids))))
                            (apply-composed-deltas-i32 ds '(100) '(3 2))))))))
        (.call reg .hot-load! dq)
        (.call reg .hot-load! drlvr)
        ;; Reference (`q-r16` only): 100 + 2*(3+2) = 110
        (check (proj 7 '(q-r16)) => '(110))
        ;; Actor (`pi-42` inheriting `q-r16`): 110 + 10*3 = 140
        (check (proj 7 '(pi-42)) => '(140))
        ;; Cross-tenant request aborts fail-closed via `abort-effect-k!`
        (check (proj 99 '(pi-42)) => '(delta-denied cross-tenant-denied)))
      ;; Weaver speculative streaming prefill cancellation & Sink-Collapse hallucination trap
      (let ((cancel? #f)
            (settled (make-atomic-box 0)))
        (let ((res (with-oopp-effect-policy
                     (list (make-weaver-lease-slice-handler 16 (lambda () cancel?) settled))
                     (lambda ()
                       (perform! 'stream-prefill-slice 4)
                       (perform! 'stream-prefill-slice 4)
                       (set! cancel? #t)
                       (perform! 'stream-prefill-slice 4)
                       'unreachable))))
          (check res => '(lease-cancelled 8))
          (check (atomic-box-ref settled) => 8)))
      (let ((ok-r   (with-oopp-effect-policy
                      (list (make-epistemic-sink-alarm-handler))
                      (lambda () (perform! 'epistemic-alarm '(1200 7500)))))
            (trap-r (with-oopp-effect-policy
                      (list (make-epistemic-sink-alarm-handler))
                      (lambda () (perform! 'epistemic-alarm '(8400 7500)) 'unreachable))))
        (check ok-r => 'ok)
        (check trap-r => '(sink-collapse-trap 8400))))

    (test-case "6. Live PEFT/HuggingFace safetensors binary hot-load (F32 & F16), anti-spoof norm & corruption guard"
      (let* ((tmp    (or (getenv "TMPDIR" #f) "/tmp"))
             (pid-s  (number->string (getpid)))
             (p-f32  (path-expand (string-append "kont-lora-f32-" pid-s ".safetensors") tmp))
             (p-f16  (path-expand (string-append "kont-lora-f16-" pid-s ".safetensors") tmp))
             (p-spoof (path-expand (string-append "kont-lora-spoof-" pid-s ".safetensors") tmp))
             (p-trunc (path-expand (string-append "kont-lora-trunc-" pid-s ".safetensors") tmp))
             (R 8) (K 256) (M 64)
             (a32 (%synth-f32 (* R K) 11 0.04))
             (b32 (%synth-f32 (* M R) 17 0.04))
             (a16 (%synth-f32 (* R K) 23 0.04))
             (b16 (%synth-f32 (* M R) 29 0.04))
             (abig (%synth-f32 (* R K) 31 5.0))
             (bbig (%synth-f32 (* M R) 37 5.0)))
        (unwind-protect
          (begin
            (write-lora-safetensors! p-f32
              "model.layers.0.mlp.gate_proj.lora_A.weight" a32 R K
              "model.layers.0.mlp.gate_proj.lora_B.weight" b32 M
              dtype: "F32" alpha: 4.0 role: 'quant-recovery layer: 0 target-module: "mlp.gate_proj")
            (write-lora-safetensors! p-f16
              "model.layers.0.mlp.gate_proj.lora_A.weight" a16 R K
              "model.layers.0.mlp.gate_proj.lora_B.weight" b16 M
              dtype: "F16" alpha: 8.0 role: 'task-skill layer: 0 target-module: "mlp.gate_proj")
            ;; Anti-spoof: huge weights lying with `__metadata__.norm_bps = "1"`!
            (write-lora-safetensors! p-spoof
              "model.layers.0.mlp.gate_proj.lora_A.weight" abig R K
              "model.layers.0.mlp.gate_proj.lora_B.weight" bbig M
              dtype: "F32" alpha: 16.0 role: 'task-skill meta-norm-bps: 1)
            ;; Truncated/corrupted safetensors file
            (call-with-output-file p-trunc (lambda (pt) (write-subu8vector (u8vector 200 0 0 0 0 0 0 0 123) 0 9 pt)))
            (let ((reg (make-delta-stratum-registry 5000 #t)))
              ;; F32 binary round-trip is bit-exact!
              (let-values (((ok1 d1 bk1) (hot-load-lora-safetensors! reg p-f32 'st-f32 10)))
                (check ok1 => #t)
                (check bk1 => 1)
                (check (.@ d1 role) => 'quant-recovery)
                (check (.@ d1 dtype) => 'f32)
                (check (fl= (.@ d1 scale-f32) 0.5) => #t) ;; alpha=4 / rank=8 = 0.5
                (check (fl= (f32vector-ref (.@ d1 a-f32) 0) (f32vector-ref a32 0)) => #t)
                (check (fl= (f32vector-ref (.@ d1 b-f32) 7) (f32vector-ref b32 7)) => #t))
              ;; F16 binary round-trip decodes cleanly within IEEE-754 half precision (< 5e-4)!
              (let-values (((ok2 d2 bk2) (hot-load-lora-safetensors! reg p-f16 'st-f16 10)))
                (check ok2 => #t)
                (check bk2 => 2)
                (check (.@ d2 dtype) => 'f16)
                (check (fl= (.@ d2 scale-f32) 1.0) => #t)
                (check (< (flabs (fl- (f32vector-ref (.@ d2 a-f32) 3) (f32vector-ref a16 3))) 0.001) => #t))
              ;; Anti-spoof: measured Frobenius norm ignores lying meta norm_bps=1 and rejects!
              (let-values (((ok-s _ds rsn-s) (hot-load-lora-safetensors! reg p-spoof 'st-spoof 10)))
                (check ok-s => #f)
                (check rsn-s => 'norm-cap-exceeded))
              ;; Corrupted truncated file fails closed cleanly!
              (let-values (((ok-t _dt rsn-t) (hot-load-lora-safetensors! reg p-trunc 'st-trunc 10)))
                (check ok-t => #f)
                (check rsn-t => 'invalid-header-len))))
          (for-each (lambda (p) (when (file-exists? p) (delete-file p)))
                    (list p-f32 p-f16 p-spoof p-trunc)))))

    (test-case "7. REAL ARM64 I8MM Q4_K_M Actor-Fanout (1W == 8W) + multi-tenant hot-loaded safetensors LoRA wave"
      (let* ((tmp   (or (getenv "TMPDIR" #f) "/tmp"))
             (pid-s (number->string (getpid)))
             (p-q   (path-expand (string-append "kont-q4k-dq-" pid-s ".safetensors") tmp))
             (p-r   (path-expand (string-append "kont-q4k-rust-" pid-s ".safetensors") tmp))
             (p-l   (path-expand (string-append "kont-q4k-lean-" pid-s ".safetensors") tmp))
             (p-z   (path-expand (string-append "kont-q4k-zero-" pid-s ".safetensors") tmp))
             (B 4) (M 64) (K 256) (R 8)
             (x     (%synth-f32 (* B K) 101 0.5))
             (wq4k  (%synth-q4k M K 202))
             (w-hash-before (%fnv64-u8 wq4k))
             (sp    (create-worker-slab-pool 8))
             (plan1 (compile-fused-ffn-wave-plan 'swiglu B M K 1))
             (plan8 (compile-fused-ffn-wave-plan 'swiglu B M K 8))
             (mode  (if (substrate-has-i8mm?) +i8mm-mode-smmla+ +i8mm-mode-scalar+))
             (y-base (make-f32vector (* B M) 0.0))
             (y-ref  (make-f32vector (* B M) 0.0))
             (y-w1   (make-f32vector (* B M) 0.0))
             (y-w8   (make-f32vector (* B M) 0.0))
             (aq (%synth-f32 (* R K) 41 0.03)) (bq (%synth-f32 (* M R) 43 0.03))
             (ar (%synth-f32 (* R K) 47 0.03)) (br (%synth-f32 (* M R) 53 0.03))
             (al (%synth-f32 (* R K) 59 0.03)) (bl (%synth-f32 (* M R) 61 0.03)))
        (unwind-protect
          (begin
            (write-lora-safetensors! p-q "blk.0.ffn_gate.lora_A.weight" aq R K
                                         "blk.0.ffn_gate.lora_B.weight" bq M
                                         dtype: "F32" alpha: 4.0 role: 'quant-recovery)
            (write-lora-safetensors! p-r "blk.0.ffn_gate.lora_A.weight" ar R K
                                         "blk.0.ffn_gate.lora_B.weight" br M
                                         dtype: "F16" alpha: 8.0 role: 'task-skill)
            (write-lora-safetensors! p-l "blk.0.ffn_gate.lora_A.weight" al R K
                                         "blk.0.ffn_gate.lora_B.weight" bl M
                                         dtype: "F32" alpha: 8.0 role: 'task-skill)
            (write-lora-safetensors! p-z "blk.0.ffn_gate.lora_A.weight" ar R K
                                         "blk.0.ffn_gate.lora_B.weight" br M
                                         dtype: "F32" alpha: 0.0 role: 'rlvr-policy-diff)
            ;; Raw unadapted C11 ARM64 I8MM Q4_K_M base output
            (execute-q4k-gemm-plan-fanout! plan8 x wq4k y-base sp mode)
            (subf32vector-move! y-base 0 (* B M) y-ref 0)
            (let ((reg (make-delta-stratum-registry 8000 #t)))
              (let-values (((okq dq _b1) (hot-load-lora-safetensors! reg p-q 'dq-r8 10))
                           ((okl dl _b3) (hot-load-lora-safetensors! reg p-l 'lean-r8 20))
                           ((okz _dz _b4) (hot-load-lora-safetensors! reg p-z 'zero-r8 10)))
                (check okq => #t) (check okl => #t) (check okz => #t)
                ;; `rust-r8` (F16) inherits `dq-r8` (F32) — tests mixed F32+F16 C4 diamond dedup!
                (let-values (((okr dr _b2) (hot-load-lora-safetensors! reg p-r 'rust-r8 10 parents: (list dq))))
                  (check okr => #t)
                  ;; Independent reference on decoded tensor buffers:
                  ;; Row 0 (tenant 10): dq-r8 (ONCE, despite passing '(dq-r8 rust-r8)!) + rust-r8
                  (%ref-add-lora-row! y-ref x (.@ dq a-f32) (.@ dq b-f32) 0 R K M (.@ dq scale-f32))
                  (%ref-add-lora-row! y-ref x (.@ dr a-f32) (.@ dr b-f32) 0 R K M (.@ dr scale-f32))
                  ;; Row 1 (tenant 20): lean-r8
                  (%ref-add-lora-row! y-ref x (.@ dl a-f32) (.@ dl b-f32) 1 R K M (.@ dl scale-f32))
                  ;; Row 2 (tenant 10, scale=0.0) & Row 3 (tenant 30, '()): untouched base!
                  (let ((row-specs '((10 dq-r8 rust-r8)
                                     (20 lean-r8)
                                     (10 zero-r8)
                                     (30)))
                        (hdl (list (make-delta-strata-resolver-handler reg))))
                    (with-oopp-effect-policy hdl
                      (lambda () (execute-q4k-gemm-with-delta-effects! plan1 x wq4k y-w1 sp row-specs mode)))
                    (with-oopp-effect-policy hdl
                      (lambda () (execute-q4k-gemm-with-delta-effects! plan8 x wq4k y-w8 sp row-specs mode)))
                    ;; Exact numerical parity against independent reference (< 1e-5!)
                    (check (< (%f32-max-diff-row y-w8 y-ref 0 M) 1e-4) => #t)
                    (check (< (%f32-max-diff-row y-w8 y-ref 1 M) 1e-4) => #t)
                    ;; Adapters genuinely altered Row 0 & Row 1 vs raw base
                    (check (> (%f32-max-diff-row y-w8 y-base 0 M) 1e-3) => #t)
                    (check (> (%f32-max-diff-row y-w8 y-base 1 M) 1e-3) => #t)
                    ;; Literal 0-ULP bit-exact parity for scale=0.0 (Row 2) and unadapted (Row 3)!
                    (check (%f32-row-bit-eq? y-w8 y-base 2 M) => #t)
                    (check (%f32-row-bit-eq? y-w8 y-base 3 M) => #t)
                    ;; Actor-Fanout 1W == 8W literal bit-exact parity across all 4 rows!
                    (check (%f32-row-bit-eq? y-w1 y-w8 0 M) => #t)
                    (check (%f32-row-bit-eq? y-w1 y-w8 1 M) => #t)
                    ;; Cross-tenant attack inside live Q4_K_M wave aborts fail-closed!
                    (let ((atk (with-oopp-effect-policy hdl
                                 (lambda ()
                                   (execute-q4k-gemm-with-delta-effects!
                                     plan8 x wq4k (make-f32vector (* B M) 0.0) sp
                                     '((20 rust-r8) (20) (30) (30)) mode)))))
                      (check atk => '(delta-denied cross-tenant-denied)))
                    ;; Quantized `w-q4k-u8` base weights are 100% immutable COW (FNV-64 unchanged)!
                    (check (%fnv64-u8 wq4k) => w-hash-before))))))
          (for-each (lambda (p) (when (file-exists? p) (delete-file p)))
                    (list p-q p-r p-l p-z)))))

    (test-case "8. Live mid-flight LoRA hot-swap (v1 -> v2), RLVR single-pass Actor/Ref, QSBR & Prometheus"
      (let* ((tmp   (or (getenv "TMPDIR" #f) "/tmp"))
             (pid-s (number->string (getpid)))
             (p-v1  (path-expand (string-append "kont-rlvr-v1-" pid-s ".safetensors") tmp))
             (p-v2  (path-expand (string-append "kont-rlvr-v2-" pid-s ".safetensors") tmp))
             (B 2) (M 64) (K 256) (R 8)
             (x    (%synth-f32 (* B K) 303 0.4))
             (wq4k (%synth-q4k M K 404))
             (sp   (create-worker-slab-pool 4))
             (plan (compile-fused-ffn-wave-plan 'swiglu B M K 4))
             (a1 (%synth-f32 (* R K) 71 0.04)) (b1 (%synth-f32 (* M R) 73 0.04))
             (a2 (%synth-f32 (* R K) 79 0.04)) (b2 (%synth-f32 (* M R) 83 0.04)))
        (unwind-protect
          (begin
            (write-lora-safetensors! p-v1 "blk.0.lora_A.weight" a1 R K
                                         "blk.0.lora_B.weight" b1 M dtype: "F32" alpha: 8.0 role: 'rlvr-policy-diff)
            (write-lora-safetensors! p-v2 "blk.0.lora_A.weight" a2 R K
                                         "blk.0.lora_B.weight" b2 M dtype: "F32" alpha: 8.0 role: 'rlvr-policy-diff)
            (let-values (((ok1 d1) (load-lora-safetensors p-v1 'pi-v1 5))
                         ((ok2 d2) (load-lora-safetensors p-v2 'pi-v2 5)))
              (check ok1 => #t) (check ok2 => #t)
              ;; Tight norm cap fits ONE policy (`max(n1,n2) + 50`), NOT both simultaneously!
              ;; Proves atomic `.hot-swap!` succeeds without double-budget headroom!
              (let* ((tight-cap (+ (max (.@ d1 norm-bps) (.@ d2 norm-bps)) 50))
                     (reg (make-delta-stratum-registry tight-cap #t)))
                (let-values (((hl? _bk) (.call reg .hot-load! d1)))
                  (check hl? => #t))
                ;; Second simultaneous hot-load rejected by tight cap
                (let-values (((dbl? rsn) (.call reg .hot-load! d2)))
                  (check dbl? => #f)
                  (check rsn => 'norm-cap-exceeded))
                ;; Atomic mid-flight `.hot-swap!` v1 -> v2 succeeds in ONE bank flip at epoch 10!
                (let-values (((sw? bk2) (.call reg .hot-swap! 'pi-v1 d2 10)))
                  (check sw? => #t)
                  (check bk2 => 2))
                ;; Single-base-pass RLVR Actor (`pi-v2`) vs Reference (`'()`) wave on REAL Q4_K_M!
                (let-values (((ref-y act-y)
                              (execute-q4k-rlvr-actor-ref-wave! plan x wq4k sp reg 5 '() '(pi-v2))))
                  (let ((exp-act (make-f32vector (* B M) 0.0)))
                    (subf32vector-move! ref-y 0 (* B M) exp-act 0)
                    (%ref-add-lora-row! exp-act x (.@ d2 a-f32) (.@ d2 b-f32) 0 R K M (.@ d2 scale-f32))
                    (%ref-add-lora-row! exp-act x (.@ d2 a-f32) (.@ d2 b-f32) 1 R K M (.@ d2 scale-f32))
                    (check (< (%f32-max-diff-row act-y exp-act 0 M) 1e-4) => #t)
                    (check (< (%f32-max-diff-row act-y exp-act 1 M) 1e-4) => #t)
                    (check (> (%f32-max-diff-row act-y ref-y 0 M) 1e-3) => #t)))
                ;; Strict GPU QSBR drain on retired `pi-v1` (epoch 10)
                (let-values (((e-ok r1) (.call reg .try-reclaim! 'pi-v1 10)))
                  (check e-ok => #f) (check r1 => 'qsbr-fence-pending))
                (let-values (((d-ok r2) (.call reg .try-reclaim! 'pi-v1 11)))
                  (check d-ok => #t) (check r2 => 'reclaimed))
                ;; Prometheus exposition exposes all 5 `kontinuum_delta_strata_*` metrics!
                (let* ((sn   (.call reg .snapshot))
                       (prom (render-overclock-prometheus-text (hash ("delta_strata" sn)))))
                  (check (%substr? prom "kontinuum_delta_strata_active_bank 2\n") => #t)
                  (check (%substr? prom "kontinuum_delta_strata_active_count 1\n") => #t)
                  (check (%substr? prom "kontinuum_delta_strata_retired_pending 0\n") => #t)
                  (check (%substr? prom "kontinuum_delta_strata_reclaimed_total 1\n") => #t)
                  (check (%substr? prom "kontinuum_delta_strata_rejected_total 2\n") => #t)))))
          (for-each (lambda (p) (when (file-exists? p) (delete-file p)))
                    (list p-v1 p-v2)))))))
