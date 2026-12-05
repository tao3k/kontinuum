;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 16 Integration Suite (Pure Prototype-Object + Live Physical `mmap`):
;;;   1. Live C11 Emergent Physical Floor Introspection (`kont_model_compute_physical_floor`)
;;;      on real on-disk zero-copy `mmap` GGUF v3 MoE checkpoint (ZERO hardcoded 5 GiB!).
;;;   2. Native Prototype-Object Diamond (`@ [ChildE2. ParentE1.]` + `=>`) lowered via
;;;      `make-model-lazy-loader-proto` onto real `mmap` byte offsets (`F_RDADVISE` /
;;;      `MADV_WILLNEED` + `MADV_DONTNEED` on tri-domain QSBR C4 dynamic unload).
;;;   3. Live Overclock Actuator (`amx-hot-expert-slots`, `spec-frontier-max-w`,
;;;      `cow-prefix-slab-budget`) and Live CPU + Apple Metal `B=1 == B=4` 0-ULP Parity
;;;      across real `MADV_DONTNEED` unload & `F_RDADVISE` lazy reload!

(import :std/test
        :std/os/pid
        (only-in :clan/poo/object .def .call)
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/csrc/ffi-arena
        :tao3k/kontinuum/profiles/inference/headroom-overclock
        :tao3k/kontinuum/server/c4-lazy-expert-loader)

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
                       (* 0.08 (- (/ (exact->inexact (modulo ns 2000)) 1000.0) 1.0))))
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

(def (%write-zero-copy-moe-gguf! path)
  (let ((kvs '(("general.architecture" str "qwen3moe") ("general.alignment" u32 32)
               ("qwen3moe.block_count" u32 2) ("qwen3moe.embedding_length" u32 64)
               ("qwen3moe.feed_forward_length" u32 64) ("qwen3moe.attention.head_count" u32 4)
               ("qwen3moe.attention.head_count_kv" u32 2) ("qwen3moe.attention.key_length" u32 16)
               ("qwen3moe.rope.freq_base" f32 10000.0)
               ("qwen3moe.expert_count" u32 4) ("qwen3moe.expert_used_count" u32 2)
               ("qwen3moe.expert_feed_forward_length" u32 64)
               ("qwen3moe.attention.layer_norm_rms_epsilon" f32 1e-6)))
        (tensors '()) (seed 1601))
    (def (add-t! name dims norm?)
      (set! seed (fx+ seed 1))
      (set! tensors (cons (list name dims (%make-det-f32-u8 (apply * dims) seed norm?)) tensors)))
    (add-t! "token_embd.weight" '(64 64) #f)
    (add-t! "output_norm.weight" '(64) #t)
    (let lp ((l 0))
      (when (fx< l 2)
        (let ((pfx (string-append "blk." (number->string l) ".")))
          (for-each
            (lambda (e) (add-t! (string-append pfx (car e)) (cadr e) (caddr e)))
            '(("attn_norm.weight" (64) #t)
              ("ffn_norm.weight" (64) #t)
              ("attn_q.weight" (64 64) #f)
              ("attn_k.weight" (64 32) #f)
              ("attn_v.weight" (64 32) #f)
              ("attn_output.weight" (64 64) #f)
              ("ffn_gate_inp.weight" (64 4) #f)
              ("ffn_gate_exps.weight" (64 64 4) #f)
              ("ffn_up_exps.weight" (64 64 4) #f)
              ("ffn_down_exps.weight" (64 64 4) #f))))
        (lp (fx+ l 1))))
    (%write-gguf-v3! path kvs (reverse tensors))))

(def (%run-trace backend model steps start-tok)
  (let* ((arena (c-kont-arena-create 32 (c-kont-model-kv-block-bytes model)))
         (eng   (c-kont-engine-create backend model arena 4 64))
         (bctx  (c-kont-batch-ctx-create model 4 64))
         (seq   (c-kont-seq-create arena 16)))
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
        (c-kont-seq-release-all seq)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (c-kont-arena-live-blocks arena) => 0)
        (c-kont-arena-destroy arena)))))

(def (%run-b4-fnv64 backend model steps start-tok)
  (let* ((arena (c-kont-arena-create 64 (c-kont-model-kv-block-bytes model)))
         (eng   (c-kont-engine-create backend model arena 4 64))
         (bctx  (c-kont-batch-ctx-create model 4 64))
         (seqs  (list (c-kont-seq-create arena 16) (c-kont-seq-create arena 16)
                      (c-kont-seq-create arena 16) (c-kont-seq-create arena 16))))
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
        (for-each c-kont-seq-release-all seqs)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (c-kont-arena-live-blocks arena) => 0)
        (c-kont-arena-destroy arena)))))

(def c4-physical-floor-mmap-overclock-test
  (test-suite "Phase 16: Pure Prototype-Object Physical mmap Lazy Loader, Emergent Floor & 0-ULP Overclock"
    (test-case "Live zero-copy GGUF v3 mmap: emergent floor, prototype C4 MADV_DONTNEED & CPU/Metal 0-ULP"
      (let* ((tdir  (path-expand (string-append "kont-p16-mmap-" (number->string (getpid))) "/tmp"))
             (gpath (path-expand "moe-zerocopy.gguf" tdir)))
        (create-directory* tdir)
        (%write-zero-copy-moe-gguf! gpath)
        (let ((model (c-kont-model-load gpath "gguf" "auto" 16)))
          (check (not (not model)) => #t)
          (dynamic-wind
            void
            (lambda ()
              (let ((rep-full (c4-model-physical-floor-report model 0 1))
                    (rep-roll (c4-model-physical-floor-report model 1 1)))
                (check (hash-get rep-full "mmap_backed") => 1)
                (check (hash-get rep-full "total_layers") => 2)
                (check (hash-get rep-full "n_routed_experts") => 4)
                (check (> (hash-get rep-full "total_routed_expert_bytes") 0) => #t)
                (check (> (hash-get rep-full "per_expert_bytes") 0) => #t)
                ;; Rolling window strictly squeezes emergent physical floor!
                (check (< (hash-get rep-roll "emergent_floor_bytes")
                          (hash-get rep-full "emergent_floor_bytes")) => #t)
                ;; Attach native prototype diamond directly onto the live zero-copy mmap model!
                (let* ((usable (* 256 1048576))
                       (ldr    (make-model-lazy-loader-proto model LeafE3Stratum. usable 0 1 1)))
                  (dynamic-wind
                    void
                    (lambda ()
                      ;; Every expert slot mapped to a REAL physical mmap file offset (< UINT64_MAX)!
                      (let ((o0 (.call ldr .mmap-offset 'floor-e0))
                            (o1 (.call ldr .mmap-offset 'parent-e1))
                            (o2 (.call ldr .mmap-offset 'child-e2))
                            (o3 (.call ldr .mmap-offset 'leaf-e3)))
                        (check (< o0 #xFFFFFFFFFFFFFFFF) => #t)
                        (check (< o0 o1) => #t)
                        (check (< o1 o2) => #t)
                        (check (< o2 o3) => #t))
                      ;; Demand-load full prototype closure (`F_RDADVISE` + `MADV_WILLNEED`) & allocate overclock
                      (check (.call ldr .load-stratum! LeafE3Stratum.) => '(floor-e0 parent-e1 child-e2 leaf-e3))
                      (check (.call ldr .alloc-overclock! +oc-lane-amx-pretrans+ (* 64 1048576)) => #t)
                      (check (.call ldr .alloc-overclock! +oc-lane-spec-tree+    (* 32 1048576)) => #t)
                      (check (.call ldr .alloc-overclock! +oc-lane-cow-prefix+   (* 32 1048576)) => #t)
                      (check (.call ldr .alloc-overclock! +oc-lane-lookahead+    (* 16 1048576)) => #t)
                      (let ((act (.call ldr .actuator-plan (hash-get rep-full "per_expert_bytes") 65536)))
                        (check (> (overclock-actuator-plan-amx-hot-expert-slots act) 0) => #t)
                        (check (>= (overclock-actuator-plan-spec-frontier-max-w act) 4) => #t)
                        (check (> (overclock-actuator-plan-cow-prefix-slab-budget act) 0) => #t))
                      ;; Live CPU & Apple Metal waves BEFORE real physical `MADV_DONTNEED` cold unload
                      (check (.call ldr .pin! 'leaf-e3) => #t)
                      (let* ((cpu-hot (%run-trace "cpu" model 4 1))
                             (cpu-b4  (%run-b4-fnv64 "cpu" model 4 1))
                             (mtl?    (= (c-kont-backend-available "metal") 1))
                             (mtl-hot (and mtl? (%run-trace "metal" model 4 1)))
                             (mtl-b4  (and mtl? (%run-b4-fnv64 "metal" model 4 1))))
                        (check (.call ldr .unpin! 'leaf-e3) => #t)
                        (.call ldr .advance-epoch!)
                        (for-each
                          (lambda (exp-id)
                            (let ((vid (.call ldr .begin-drain! #f)))
                              (check vid => exp-id)
                              (check (.call ldr .complete-drain! vid 10 10 11 #f) => #t)
                              (check (.call ldr .node-state vid) => +lazy-state-cold-mmap+)))
                          '(leaf-e3 child-e2 parent-e1))
                        (check (.call ldr .begin-drain! #t) => #f)
                        (check (.call ldr .node-state 'floor-e0) => +lazy-state-hot-resident+)
                        ;; Physical `F_RDADVISE` / `MADV_WILLNEED` reload -> exact 0-ULP!
                        (check (.call ldr .load-stratum! LeafE3Stratum.) => '(floor-e0 parent-e1 child-e2 leaf-e3))
                        (let ((cpu-rel (%run-trace "cpu" model 4 1))
                              (cpu-rel-b4 (%run-b4-fnv64 "cpu" model 4 1)))
                          (check cpu-rel => cpu-hot)
                          (check cpu-rel-b4 => cpu-b4)
                          (check (cdr (car (reverse cpu-rel))) => cpu-b4))
                        (when mtl?
                          (let ((mtl-rel (%run-trace "metal" model 4 1))
                                (mtl-rel-b4 (%run-b4-fnv64 "metal" model 4 1)))
                            (check mtl-rel => mtl-hot)
                            (check mtl-rel-b4 => mtl-b4)
                            (check (cdr (car (reverse mtl-rel))) => mtl-b4)
                            (check (map car mtl-rel) => (map car cpu-hot))))))
                    (lambda () (.call ldr .destroy!))))))
            (lambda ()
              (c-kont-model-destroy model)
              (when (file-exists? gpath) (delete-file gpath))
              (when (file-exists? tdir) (delete-directory tdir)))))))))
