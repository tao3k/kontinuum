;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 16-17 Integration Suite (Pure Prototype-Object + Live 3-Segment Physical `mmap`):
;;;   1. Live C11 Emergent Physical Floor Introspection on a multi-MB zero-copy GGUF v3
;;;      MoE checkpoint (`H=256, F_exp=256, 4E, 2L` -> 256 KiB = 16 VM pages per segment!).
;;;   2. 3-Segment `(gate, up, down)` physical `mmap` offsets (`count == 3`), real OS
;;;      `mincore()` physical RSS reduction after 3-segment `MADV_DONTNEED` C4 drain!
;;;   3. Automatic MoE Inference-Loop Wave Touch (`kont_model_lazy_wave_enter/exit`):
;;;      zero manual load calls -> live CPU inference automatically loads & pins active
;;;      experts and unpins cleanly on wave completion!
;;;   4. Native `HeadroomGovernorProto.` closed-loop `.reconcile-pressure!` dynamically
;;;      overclocking UP under abundant headroom and shedding in C4 order + draining
;;;      non-floor experts under hard/crit pressure, NEVER touching `AnchorFloor`!
;;;   5. Live CPU & Apple Metal `B=1 == B=4` 0-ULP Parity across real physical unload & reload!

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/test
        :std/os/pid
        (only-in :clan/poo/object .def .call)
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/profiles/inference/headroom-overclock
        :tao3k/kontinuum/runtime/residency/stratum-lazy-loader
        :tao3k/kontinuum/runtime/residency/host-load-balancer
        :tao3k/kontinuum/runtime/residency/cadence-orchestrator)

(export c4-physical-floor-mmap-overclock-test)

;; Pure native prototype diamond bound to physical layer-0 experts 0..3 in zero-copy GGUF mmap:
(.def (FloorE0Stratum. @ ResidencyStratum.)
  floor-strata: => (lambda (xs) (stratum-append-floor xs 'floor-e0 0 0 "gguf:l0e0")))

(.def (ParentE1Stratum. @ FloorE0Stratum.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'parent-e1 0 1 "gguf:l0e1")))

(.def (ChildE2Stratum. @ ParentE1Stratum.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'child-e2 0 2 "gguf:l0e2")))

(.def (LeafE3Stratum. @ [ChildE2Stratum. ParentE1Stratum.])
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'leaf-e3 0 3 "gguf:l0e3")))

(def (%u32-le v)
  (let ((u (make-u8vector 4 0)))
    (u8vector-set! u 0 (bitwise-and v #xFF))
    (u8vector-set! u 1 (bitwise-and (arithmetic-shift v -8) #xFF))
    (u8vector-set! u 2 (bitwise-and (arithmetic-shift v -16) #xFF))
    (u8vector-set! u 3 (bitwise-and (arithmetic-shift v -24) #xFF))
    u))

(def (%u64-le v)
  (let ((u (make-u8vector 8 0)))
    (let lp ((i 0))
      (when (fx< i 8)
        (u8vector-set! u i (bitwise-and (arithmetic-shift v (fx* -8 i)) #xFF))
        (lp (fx+ i 1))))
    u))

(def (%f32-le x) (%u32-le (##flonum->ieee754-32 (exact->inexact x))))

(def (%make-det-f32-u8 n seed norm?)
  (let ((u (make-u8vector (fx* n 4) 0)))
    (let lp ((i 0) (s (bitwise-and (+ (* seed 1103515245) 12345) #x7FFFFFFF)))
      (when (fx< i n)
        (let* ((ns   (bitwise-and (+ (* s 1103515245) 12345) #x7FFFFFFF))
               (v    (if norm?
                       (+ 0.9 (* 0.2 (/ (exact->inexact (modulo ns 1000)) 1000.0)))
                       (* 0.04 (- (/ (exact->inexact (modulo ns 2000)) 1000.0) 1.0))))
               (bits (##flonum->ieee754-32 v))
               (off  (fx* i 4)))
          (u8vector-set! u off         (bitwise-and bits #xFF))
          (u8vector-set! u (fx+ off 1) (bitwise-and (arithmetic-shift bits -8) #xFF))
          (u8vector-set! u (fx+ off 2) (bitwise-and (arithmetic-shift bits -16) #xFF))
          (u8vector-set! u (fx+ off 3) (bitwise-and (arithmetic-shift bits -24) #xFF))
          (lp (fx+ i 1) ns))))
    u))

(def (%write-gguf-v3! path kvs tensors)
  (call-with-output-file (list path: path create: 'maybe truncate: #t)
    (lambda (op)
      (let ((pos 0) (zeros (make-u8vector 32 0)))
        (def (wr! u) (let ((n (u8vector-length u))) (write-subu8vector u 0 n op) (set! pos (+ pos n))))
        (def (wr-str! s) (let ((b (string->bytes s))) (wr! (%u64-le (u8vector-length b))) (wr! b)))
        (def (pad32 n) (bitwise-and (- 32 (bitwise-and n 31)) 31))
        (def (wr-pad32! n)
          (let ((rem (pad32 n)))
            (when (> rem 0) (write-subu8vector zeros 0 rem op) (set! pos (+ pos rem)))))
        (wr! (%u32-le #x46554747))
        (wr! (%u32-le 3))
        (wr! (%u64-le (length tensors)))
        (wr! (%u64-le (length kvs)))
        (for-each
          (lambda (kv)
            (wr-str! (car kv))
            (case (cadr kv)
              ((u32) (wr! (%u32-le 4)) (wr! (%u32-le (caddr kv))))
              ((f32) (wr! (%u32-le 6)) (wr! (%f32-le (caddr kv))))
              ((str) (wr! (%u32-le 8)) (wr-str! (caddr kv)))))
          kvs)
        (let ((off 0))
          (for-each
            (lambda (t)
              (let ((dims (cadr t)) (nlen (u8vector-length (caddr t))))
                (wr-str! (car t))
                (wr! (%u32-le (length dims)))
                (for-each (lambda (d) (wr! (%u64-le d))) dims)
                (wr! (%u32-le 0))
                (wr! (%u64-le off))
                (set! off (+ off nlen (pad32 nlen)))))
            tensors))
        (wr-pad32! pos)
        (for-each (lambda (t) (let ((d (caddr t))) (wr! d) (wr-pad32! (u8vector-length d))))
                  tensors)))))

(def (%write-multi-mb-zero-copy-moe-gguf! path)
  ;; H=256, F_exp=256, 4 experts, 2 layers (~7.1 MiB GGUF -> 256 KiB = 16 VM pages per gate/up/down segment!)
  (let ((kvs '(("general.architecture" str "qwen3moe") ("general.alignment" u32 32)
               ("qwen3moe.block_count" u32 2) ("qwen3moe.embedding_length" u32 256)
               ("qwen3moe.feed_forward_length" u32 256) ("qwen3moe.attention.head_count" u32 4)
               ("qwen3moe.attention.head_count_kv" u32 2) ("qwen3moe.attention.key_length" u32 64)
               ("qwen3moe.rope.freq_base" f32 10000.0)
               ("qwen3moe.expert_count" u32 4) ("qwen3moe.expert_used_count" u32 2)
               ("qwen3moe.expert_feed_forward_length" u32 256)
               ("qwen3moe.attention.layer_norm_rms_epsilon" f32 1e-6)))
        (tensors '()) (seed 1701))
    (def (add-t! name dims norm?)
      (set! seed (fx+ seed 1))
      (set! tensors (cons (list name dims (%make-det-f32-u8 (apply * dims) seed norm?)) tensors)))
    (add-t! "token_embd.weight" '(256 64) #f)
    (add-t! "output_norm.weight" '(256) #t)
    (let lp ((l 0))
      (when (fx< l 2)
        (let ((pfx (string-append "blk." (number->string l) ".")))
          (for-each
            (lambda (e) (add-t! (string-append pfx (car e)) (cadr e) (caddr e)))
            '(("attn_norm.weight" (256) #t)
              ("ffn_norm.weight" (256) #t)
              ("attn_q.weight" (256 256) #f)
              ("attn_k.weight" (256 128) #f)
              ("attn_v.weight" (256 128) #f)
              ("attn_output.weight" (256 256) #f)
              ("ffn_gate_inp.weight" (256 4) #f)
              ("ffn_gate_exps.weight" (256 256 4) #f)
              ("ffn_up_exps.weight" (256 256 4) #f)
              ("ffn_down_exps.weight" (256 256 4) #f))))
        (lp (fx+ l 1))))
    (%write-gguf-v3! path kvs (reverse tensors))))

(def (%run-trace backend model steps start-tok)
  (let* ((arena (emmu-arena-create 32 (c-kont-model-kv-block-bytes model)))
         (eng   (c-kont-engine-create backend model arena 4 64))
         (bctx  (c-kont-batch-ctx-create model 4 64))
         (seq   (emmu-seq-create arena 16)))
    (dynamic-wind
      void
      (lambda ()
        (let lp ((pos 0) (tok start-tok) (acc '()))
          (if (fx>= pos steps)
            (reverse acc)
            (begin
              (c-kont-batch-reset bctx)
              (c-kont-batch-push-unmasked bctx seq pos tok)
              (check (c-kont-engine-batch-exec eng bctx 1 1) => 1)
              (lp (fx+ pos 1)
                  (c-kont-batch-result-token bctx 0)
                  (cons (cons (c-kont-batch-result-token bctx 0)
                              (c-kont-engine-batch-logits-fnv64 eng 0))
                        acc))))))
      (lambda ()
        (emmu-seq-release-all! seq)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (emmu-arena-live-blocks arena) => 0)
        (emmu-arena-destroy! arena)))))

(def (%run-b4-fnv64 backend model steps start-tok)
  (let* ((arena (emmu-arena-create 64 (c-kont-model-kv-block-bytes model)))
         (eng   (c-kont-engine-create backend model arena 4 64))
         (bctx  (c-kont-batch-ctx-create model 4 64))
         (seqs  (list (emmu-seq-create arena 16) (emmu-seq-create arena 16)
                      (emmu-seq-create arena 16) (emmu-seq-create arena 16))))
    (dynamic-wind
      void
      (lambda ()
        (let lp ((pos 0) (tok start-tok))
          (if (fx>= pos steps)
            (let ((h0 (c-kont-engine-batch-logits-fnv64 eng 0)))
              (check h0 => (c-kont-engine-batch-logits-fnv64 eng 1))
              (check h0 => (c-kont-engine-batch-logits-fnv64 eng 2))
              (check h0 => (c-kont-engine-batch-logits-fnv64 eng 3))
              h0)
            (begin
              (c-kont-batch-reset bctx)
              (for-each (lambda (s) (c-kont-batch-push-unmasked bctx s pos tok)) seqs)
              (check (c-kont-engine-batch-exec eng bctx 1 1) => 4)
              (lp (fx+ pos 1) (c-kont-batch-result-token bctx 0))))))
      (lambda ()
        (for-each emmu-seq-release-all! seqs)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (emmu-arena-live-blocks arena) => 0)
        (emmu-arena-destroy! arena)))))

(def c4-physical-floor-mmap-overclock-test
  (test-suite "Phase 16-17: 3-Segment Physical mmap, mincore RSS Drop, Auto-Wave Touch & HeadroomGovernorProto"
    (test-case "Multi-MB zero-copy GGUF v3 mmap: 3-segment extents, auto-wave load, real mincore drop, closed-loop governor & 0-ULP"
      (let* ((tdir  (path-expand (string-append "kont-p17-mmap-" (number->string (getpid))) "/tmp"))
             (gpath (path-expand "moe-multimb.gguf" tdir)))
        (create-directory* tdir)
        (%write-multi-mb-zero-copy-moe-gguf! gpath)
        (let ((model (c-kont-model-load gpath "gguf" "auto" 16)))
          (check (not (not model)) => #t)
          (dynamic-wind
            void
            (lambda ()
              (let ((rep-full (c4-model-physical-floor-report model 0 1))
                    (rep-roll (c4-model-physical-floor-report model 1 1)))
                (check (hash-get rep-full "mmap_backed") => 1)
                (check (< (hash-get rep-roll "emergent_floor_bytes")
                          (hash-get rep-full "emergent_floor_bytes")) => #t)
                ;; Attach closed-loop `HeadroomGovernorProto.` onto the live multi-MB zero-copy mmap model
                (let* ((usable (* 256 1048576))
                       (gov    (make-model-headroom-governor-proto model LeafE3Stratum. usable 0 1 1)))
                  (dynamic-wind
                    void
                    (lambda ()
                      ;; 1. Verify ALL 3 physical mmap segments (`gate`, `up`, `down`) per expert = 256 KiB each!
                      (for-each
                        (lambda (id)
                          (check (.call gov .segment-count id) => 3)
                          (let ((s0 (.call gov .segment-offset id 0))
                                (s1 (.call gov .segment-offset id 1))
                                (s2 (.call gov .segment-offset id 2)))
                            (check (< s0 s1) => #t)
                            (check (< s1 s2) => #t)
                            (check (.call gov .segment-len id 0) => 262144)
                            (check (.call gov .segment-len id 1) => 262144)
                            (check (.call gov .segment-len id 2) => 262144)))
                        '(floor-e0 parent-e1 child-e2 leaf-e3))
                      ;; 2. AUTOMATIC inference-loop lazy wave touch: ZERO manual load calls yet!
                      (check (hash-get (.call gov .telemetry) "lazy_loads") => 0)
                      (let* ((cpu-hot (%run-trace "cpu" model 4 1))
                             (cpu-b4  (%run-b4-fnv64 "cpu" model 4 1))
                             (mtl?    (= (c-kont-backend-available "metal") 1))
                             (mtl-hot (and mtl? (%run-trace "metal" model 4 1)))
                             (mtl-b4  (and mtl? (%run-b4-fnv64 "metal" model 4 1)))
                             (tel-w   (.call gov .telemetry)))
                        ;; Live CPU MoE router AUTOMATICALLY lazy-loaded & pinned/unpinned routed experts!
                        (check (> (hash-get tel-w "lazy_loads") 0) => #t)
                        (check (hash-get tel-w "pinned_slots") => 0)
                        ;; Ensure all 4 slots are hot & faulted in, measure real OS `mincore()` physical RSS!
                        (.call gov .load-stratum! LeafE3Stratum.)
                        (let ((rss-hot (.call gov .resident-mmap-bytes)))
                          (check (> rss-hot 0) => #t)
                          ;; 3. Closed-loop `HeadroomGovernorProto.` scales overclock UP under abundant headroom!
                          (let ((r-up (.call gov .reconcile-pressure! 10 10)))
                            (check (hash-get r-up "action") => 'overclock-scaled-up)
                            (check (> (hash-get r-up "overclock_added_bytes") 0) => #t))
                          ;; 4. Push usage above hard-pct (90%) -> `.reconcile-pressure!` sheds overclock in C4 order!
                          (let* ((tel-b (.call gov .telemetry))
                                 (free-b (hash-get tel-b "free_headroom_bytes")))
                            (check (.call gov .alloc-overclock! +oc-lane-lookahead+ (quotient (* free-b 90) 100)) => #t)
                            (.call gov .advance-epoch!)
                            (let ((r-shed (.call gov .reconcile-pressure! 50 50)))
                              (check (or (eq? (hash-get r-shed "action") 'pressure-shed)
                                         (eq? (hash-get r-shed "action") 'crit-shed)) => #t)
                              (check (> (hash-get r-shed "shed_bytes") 0) => #t)))
                          ;; 5. Drain ephemeral auto-loaded layer-1 experts (rank 255) FIRST, then exact C4
                          ;;    prototype diamond order on layer-0 (`leaf-e3 -> child-e2 -> parent-e1`),
                          ;;    issuing 3-segment `MADV_DONTNEED` (`gate + up + down`) and verifying real OS
                          ;;    `mincore()` physical RSS STRICTLY DROPS!
                          (.call gov .advance-epoch!)
                          (let ((l1-drained 0)
                                (l0-drained '()))
                            (let drain-all ()
                              (let ((vid (.call gov .begin-drain! #t)))
                                (when vid
                                  (check (.call gov .complete-drain! vid 100 100 101 #f) => #t)
                                  (if (pair? vid)
                                    (begin
                                      (check (car vid) => 1)
                                      (set! l1-drained (fx+ l1-drained 1)))
                                    (begin
                                      (check (.call gov .node-state vid) => +lazy-state-cold-mmap+)
                                      (set! l0-drained (cons vid l0-drained))))
                                  (drain-all))))
                            ;; Both auto-touched layer-1 experts AND exact C4 layer-0 diamond were drained!
                            (check (> l1-drained 0) => #t)
                            (check (reverse l0-drained) => '(leaf-e3 child-e2 parent-e1)))
                          ;; AnchorFloor (`floor-e0`, `c4_rank = 0`) is NEVER evicted!
                          (check (.call gov .begin-drain! #t) => #f)
                          (check (.call gov .node-state 'floor-e0) => +lazy-state-hot-resident+)
                          (let* ((rss-after (.call gov .resident-mmap-bytes))
                                 (tel-drain (.call gov .telemetry))
                                 (adv-bytes (hash-get tel-drain "advised_dontneed_bytes"))
                                 (recl-b4   (hash-get tel-drain "reclaimable_mmap_bytes")))
                            ;; OS `madvise(MADV_DONTNEED) == 0` verified across all 3 segments (`gate+up+down`)
                            ;; of >= 3 drained experts (`>= 2 MiB` page-aligned reclaim!) + active RSS drops!
                            (check (>= adv-bytes (* 2 1048576)) => #t)
                            (check (> recl-b4 0) => #t)
                            (check (< rss-after rss-hot) => #t)
                            ;; 6. Re-execute live CPU & Metal waves (auto lazy-reloads 3-segment mmap!) -> 0-ULP exact!
                            (let ((cpu-rel (%run-trace "cpu" model 4 1))
                                  (cpu-rel-b4 (%run-b4-fnv64 "cpu" model 4 1)))
                              (check cpu-rel => cpu-hot)
                              (check cpu-rel-b4 => cpu-b4)
                              (check (cdr (car (reverse cpu-rel))) => cpu-b4)
                              ;; Auto-reloading routed experts reduced reclaimable cold bytes back down!
                              (check (< (hash-get (.call gov .telemetry) "reclaimable_mmap_bytes") recl-b4) => #t))
                            (when mtl?
                              (let ((mtl-rel (%run-trace "metal" model 4 1))
                                    (mtl-rel-b4 (%run-b4-fnv64 "metal" model 4 1)))
                                (check mtl-rel => mtl-hot)
                                (check mtl-rel-b4 => mtl-b4)
                                (check (cdr (car (reverse mtl-rel))) => mtl-b4)
                                (check (map car mtl-rel) => (map car cpu-hot))))))))
                    (lambda () (.call gov .destroy!))))))
            (lambda ()
              (c-kont-model-destroy model)
              (when (file-exists? gpath) (delete-file gpath))
              (when (file-exists? tdir) (delete-directory tdir)))))))

    (test-case "Phase 18: Metal-First Zero-Copy mmap MoE (0 copied bytes), Hardware GPU Fence QSBR & Auto GPU Wave Reload 0-ULP"
      (when (= (c-kont-backend-available "metal") 1)
        (let* ((tdir  (path-expand (string-append "kont-p18-metal-zc-" (number->string (getpid))) "/tmp"))
               (gpath (path-expand "moe-metal-zc.gguf" tdir)))
          (create-directory* tdir)
          (%write-multi-mb-zero-copy-moe-gguf! gpath)
          (let ((model (c-kont-model-load gpath "gguf" "auto" 16)))
            (check (not (not model)) => #t)
            (dynamic-wind
              void
              (lambda ()
                (let* ((rep    (c4-model-physical-floor-report model 0 1))
                       (routed (hash-get rep "total_routed_expert_bytes"))
                       (usable (* 256 1048576))
                       (gov    (make-model-headroom-governor-proto model LeafE3Stratum. usable 0 1 1)))
                  (dynamic-wind
                    void
                    (lambda ()
                      ;; ZERO CPU calls! Run Metal-only B=1 & B=4 waves on zero-copy mmap MoE weights!
                      (check (hash-get (.call gov .telemetry) "lazy_loads") => 0)
                      (check (hash-get (.call gov .telemetry) "gpu_fence_epoch") => 0)
                      (let* ((mtl-hot (%run-trace "metal" model 2 1))
                             (mtl-b4  (%run-b4-fnv64 "metal" model 2 1))
                             (tel1    (.call gov .telemetry)))
                        ;; 1. PROVE 100% Zero-Copy Metal mmap binding: ZERO copied MoE bytes!
                        (check (hash-get tel1 "gpu_copied_moe_bytes") => 0)
                        (check (hash-get tel1 "gpu_zero_copy_moe_bytes") => routed)
                        ;; 2. PROVE Metal-only waves automatically populated GPU fence & lazy_loads!
                        (check (> (hash-get tel1 "gpu_fence_epoch") 0) => #t)
                        (check (>= (hash-get tel1 "gpu_wave_retires") 4) => #t)
                        (check (> (hash-get tel1 "lazy_loads") 0) => #t)
                        ;; Ensure all layer-0 strata loaded & measure hot active RSS
                        (.call gov .load-stratum! LeafE3Stratum.)
                        (let ((rss-hot (.call gov .resident-mmap-bytes))
                              (ep-gpu0 (hash-get (.call gov .telemetry) "gpu_fence_epoch")))
                          ;; 3. Advance epoch_clock PAST current hardware `gpu_fence_epoch` to test
                          ;;    fail-closed hardware GPU fence QSBR guard!
                          (let lp-ep ((i 0))
                            (when (< i (+ ep-gpu0 2))
                              (.call gov .advance-epoch!)
                              (lp-ep (fx+ i 1))))
                          (let ((vid (.call gov .begin-drain! #t)))
                            (check (not (not vid)) => #t)
                            ;; Real hardware `gpu_fence_epoch <= retire_epoch` MUST defer drain fail-closed!
                            (check (.call gov .complete-drain! vid 999999 ep-gpu0 +lazy-no-parked-epoch+ #f) => #f)
                            (check (> (hash-get (.call gov .telemetry) "qsbr_deferred") 0) => #t)
                            ;; Run a fresh Metal engine wave sequence whose hardware `mc->retired_epoch`
                            ;; strictly surpasses `retire_epoch` (`retire-need + 2` steps)!
                            (let ((retire-need (hash-get (.call gov .telemetry) "epoch_clock")))
                              (%run-trace "metal" model (+ retire-need 2) 1)
                              (let ((hw-gpu-ep (hash-get (.call gov .telemetry) "gpu_fence_epoch")))
                                (check (> hw-gpu-ep retire-need) => #t)
                                ;; Now complete drain using REAL hardware `gpu_fence_epoch`!
                                (check (.call gov .complete-drain! vid 999999 hw-gpu-ep +lazy-no-parked-epoch+ #f) => #t)
                                ;; Drain all remaining non-floor slots using REAL hardware `hw-gpu-ep`!
                                (let drain-rest ()
                                  (let ((v2 (.call gov .begin-drain! #t)))
                                    (when v2
                                      (check (.call gov .complete-drain! v2 999999 hw-gpu-ep +lazy-no-parked-epoch+ #f) => #t)
                                      (drain-rest))))))
                            ;; AnchorFloor never evicted, verified 3-segment MADV_DONTNEED & RSS drop!
                            (check (.call gov .begin-drain! #t) => #f)
                            (check (.call gov .node-state 'floor-e0) => +lazy-state-hot-resident+)
                            (let* ((tel-d (.call gov .telemetry))
                                   (recl0 (hash-get tel-d "reclaimable_mmap_bytes"))
                                   (rss-after (.call gov .resident-mmap-bytes)))
                              (check (>= (hash-get tel-d "advised_dontneed_bytes") (* 2 1048576)) => #t)
                              (check (> recl0 0) => #t)
                              (check (< rss-after rss-hot) => #t)
                              ;; 4. Re-execute Metal-only waves -> auto GPU reload + 0-ULP B=1 == B=4 exact!
                              (let ((mtl-rel    (%run-trace "metal" model 2 1))
                                    (mtl-rel-b4 (%run-b4-fnv64 "metal" model 2 1)))
                                (check mtl-rel => mtl-hot)
                                (check mtl-rel-b4 => mtl-b4)
                                (check (cdr (car (reverse mtl-rel))) => mtl-b4)
                                (check (< (hash-get (.call gov .telemetry) "reclaimable_mmap_bytes") recl0) => #t)
                                ;; Closed-loop governor auto-reads real hardware GPU fence epoch (`#f`)!
                                (let ((r-auto (.call gov .reconcile-pressure! 999999 #f)))
                                  (check (> (hash-get r-auto "gpu_fence_epoch") 0) => #t)
                                  (check (hash-get r-auto "gpu_zero_copy_moe_bytes") => routed))))))))
                    (lambda () (.call gov .destroy!)))))
              (lambda ()
                (c-kont-model-destroy model)
                (when (file-exists? gpath) (delete-file gpath))
                (when (file-exists? tdir) (delete-directory tdir))))))))

    (test-case "Phase 19: Tier-1 Hot-Expert Contiguous Pool Actuator, C4 Pressure Shrink & Cross-Engine Strict GPU Fence"
      (when (= (c-kont-backend-available "metal") 1)
        (let* ((tdir  (path-expand (string-append "kont-p19-hotpool-" (number->string (getpid))) "/tmp"))
               (gpath (path-expand "moe-hotpool.gguf" tdir)))
          (create-directory* tdir)
          (%write-multi-mb-zero-copy-moe-gguf! gpath)
          (let ((model (c-kont-model-load gpath "gguf" "auto" 16)))
            (check (not (not model)) => #t)
            (dynamic-wind
              void
              (lambda ()
                ;; Tight 32 MiB usable budget so Tier-1 AMX lane holds a bounded number of 768 KiB hot slabs
                (let* ((usable (* 32 1048576))
                       (gov    (make-model-headroom-governor-proto model LeafE3Stratum. usable 0 1 1)))
                  (dynamic-wind
                    void
                    (lambda ()
                      ;; 1. Live Metal waves automatically accumulate real GPU routing hit counts!
                      (let* ((mtl-hot (%run-trace "metal" model 3 1))
                             (mtl-b4  (%run-b4-fnv64 "metal" model 3 1))
                             (hits-sum (+ (.call gov .slot-hits 'floor-e0)
                                          (.call gov .slot-hits 'parent-e1)
                                          (.call gov .slot-hits 'child-e2)
                                          (.call gov .slot-hits 'leaf-e3))))
                        (check (> hits-sum 0) => #t)
                        ;; 2. Closed-loop `.reconcile-pressure!` scales Tier-1 UP AND promotes contiguous slabs!
                        (let* ((r-up   (.call gov .reconcile-pressure! 999999 #f))
                               (tel-up (.call gov .telemetry)))
                          (check (hash-get r-up "action") => 'overclock-scaled-up)
                          (check (> (hash-get r-up "hot_pool_slots") 0) => #t)
                          (check (> (hash-get tel-up "hot_pool_promotions") 0) => #t)
                          (check (<= (hash-get tel-up "hot_pool_bytes")
                                     (hash-get tel-up "oc_amx_pretrans_bytes")) => #t)
                          ;; Bit-exact 0-ULP `memcmp == 0` audit of every promoted contiguous slab vs source mmap!
                          (check (.call gov .verify-hot-pool-0ulp) => #t)
                          ;; 3. Shed Tier-1 AMX overclock all the way down -> `.sync-overclock-actuators!`
                          ;;    evicts contiguous hot slabs in strict C4 order & preserves `pool <= oc_amx`!
                          (let ((oc-tot (hash-get tel-up "overclock_total_bytes")))
                            (check (> (.call gov .shed-overclock! oc-tot) 0) => #t)
                            (check (> (.call gov .sync-overclock-actuators!) 0) => #t)
                            (let ((tel-sh (.call gov .telemetry)))
                              (check (hash-get tel-sh "oc_amx_pretrans_bytes") => 0)
                              (check (hash-get tel-sh "hot_pool_slots") => 0)
                              (check (hash-get tel-sh "hot_pool_bytes") => 0)
                              (check (> (hash-get tel-sh "hot_pool_evictions") 0) => #t)
                              (check (.call gov .verify-hot-pool-0ulp) => #t)))
                          ;; 4. Cross-engine strict GPU fence monotonicity: a brand-new 2nd Metal engine
                          ;;    submitting step 1 (`submit_epoch = 1`) MUST strictly advance `gpu_fence_epoch`!
                          (let ((ep-before (hash-get (.call gov .telemetry) "gpu_fence_epoch")))
                            (check (> ep-before 1) => #t)
                            (%run-trace "metal" model 1 1)
                            (let ((ep-after (hash-get (.call gov .telemetry) "gpu_fence_epoch")))
                              (check ep-after => (+ ep-before 1))))
                          ;; 5. Live Metal `B=1 == B=4` 0-ULP parity across promotion, shrink & engine restart!
                          (let ((mtl-rel    (%run-trace "metal" model 3 1))
                                (mtl-rel-b4 (%run-b4-fnv64 "metal" model 3 1)))
                            (check mtl-rel => mtl-hot)
                            (check mtl-rel-b4 => mtl-b4)
                            (check (cdr (car (reverse mtl-rel))) => mtl-b4)))))
                    (lambda () (.call gov .destroy!)))))
              (lambda ()
                (c-kont-model-destroy model)
                (when (file-exists? gpath) (delete-file gpath))
                (when (file-exists? tdir) (delete-directory tdir))))))))))
