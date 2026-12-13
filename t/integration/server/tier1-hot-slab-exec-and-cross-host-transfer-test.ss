;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 23 Integration Suite (`tier1-hot-slab-exec-and-cross-host-transfer-test.ss`):
;;;   1. Live CPU MoE (`csrc/core/mla_moe.c`) Direct Tier-1 16 KiB-Aligned Contiguous
;;;      Hot-Expert Slab Execution (`hot_pool_dispatch_hits > 0`) & 0-ULP Logits Parity:
;;;      - Runs baseline cold-mmap CPU MoE inference (`B=1 == B=4`) -> captures FNV-64.
;;;      - Promotes active Zipfian experts into Tier-1 `oc_amx_pretrans` contiguous
;;;        `(gate|up|down)` slabs (`c4-lazy-handle-sync-hot-pool!`).
;;;      - Verifies Apple Silicon Metal `newBufferWithBytesNoCopy:` unified-memory zero-copy
;;;        wrapping (`c4-lazy-handle-hot-slab-metal-nocopy?` == `#t`) on every promoted slab!
;;;      - Runs live CPU MoE inference AGAIN -> proves `hot_pool_dispatch_hits > 0`
;;;        (real GEMM execution straight from 16 KiB-aligned Tier-1 slabs!) AND bit-exact
;;;        0-ULP FNV-64 parity against baseline cold `mmap` AND Apple Metal `B=1 == B=4`!
;;;   2. Live 2-Node Cross-Host Bit-31 Raw-Slab Federated Expert Transport
;;;      (`server/actor-protocol/expert-raw-slab-lane.ss`, Lean 4 Theorem 22):
;;;      - Streams multi-chunk `<= 64 KiB` zero-serde Bit-31 raw binary frames over real
;;;        encrypted mTLS (`ensemble-host-send-raw-slab! zero-copy?: #t`) from Node A -> Node B.
;;;      - Verifies out-of-bounds chunk rejection & single-bit tamper rejection fail-closed!
;;;      - Imports reassembled expert slabs directly into Node B's Tier-1 `oc_amx_pretrans`
;;;        hot-expert pool (`rc == 2`), verifies Metal `NoCopy` on Node B, and proves
;;;        Node B executes live CPU MoE directly off the transferred Tier-1 slabs
;;;        (`hot_pool_dispatch_hits > 0`) with 0-ULP identical FNV-64 logits to Node A!

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :std/test
        :std/actor
        :std/io
        :std/net/address
        :std/os/pid
        :std/string/utf8
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        (only-in :clan/poo/object .def .o .@ .call .mix)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/residency/stratum-lazy-loader
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/expert-mesh/raw-slab-lane)

(export tier1-hot-slab-exec-and-cross-host-transfer-test)

(def %p23-pass (string->utf8 "kont-p23-raw-slab-pass"))

(.def (ExecFloorE0. @ ResidencyStratum.)
  floor-strata: => (lambda (xs) (stratum-append-floor xs 'floor-e0 0 0 "gguf:l0e0")))

(.def (ExecBranchE1. @ ExecFloorE0.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'exp-e1 0 1 "gguf:l0e1")))

(.def (ExecBranchE2. @ ExecFloorE0.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'exp-e2 0 2 "gguf:l0e2")))

(.def (ExecLeafE3. @ [ExecBranchE2. ExecBranchE1.])
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'exp-e3 0 3 "gguf:l0e3")))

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

(def (%write-moe-gguf! path)
  (let ((kvs '(("general.architecture" str "qwen3moe") ("general.alignment" u32 32)
               ("qwen3moe.block_count" u32 2) ("qwen3moe.embedding_length" u32 256)
               ("qwen3moe.feed_forward_length" u32 256) ("qwen3moe.attention.head_count" u32 4)
               ("qwen3moe.attention.head_count_kv" u32 2) ("qwen3moe.attention.key_length" u32 64)
               ("qwen3moe.rope.freq_base" f32 10000.0)
               ("qwen3moe.expert_count" u32 4) ("qwen3moe.expert_used_count" u32 2)
               ("qwen3moe.expert_feed_forward_length" u32 256)
               ("qwen3moe.attention.layer_norm_rms_epsilon" f32 1e-6)))
        (tensors '()) (seed 9001))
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

(def (%make-node-host root-cap root-did expire)
  (let* ((ks  (make-memory-keystore %p23-pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

(def (%run-b1-and-b4 backend model steps)
  (let* ((arena (emmu-arena-create 64 (c-kont-model-kv-block-bytes model)))
         (eng   (c-kont-engine-create backend model arena 4 64))
         (bctx  (c-kont-batch-ctx-create model 4 64))
         (s1    (emmu-seq-create arena 16))
         (s4    (list (emmu-seq-create arena 16) (emmu-seq-create arena 16)
                      (emmu-seq-create arena 16) (emmu-seq-create arena 16))))
    (dynamic-wind
      void
      (lambda ()
        (let ((h1 (let lp ((p 0) (tok 1))
                    (if (fx>= p steps)
                      (c-kont-engine-batch-logits-fnv64 eng 0)
                      (begin
                        (c-kont-batch-reset bctx)
                        (c-kont-batch-push-unmasked bctx s1 p tok)
                        (check (c-kont-engine-batch-exec eng bctx 1 1) => 1)
                        (lp (fx+ p 1) (c-kont-batch-result-token bctx 0))))))
              (h4 (let lp ((p 0) (tok 1))
                    (if (fx>= p steps)
                      (let ((r0 (c-kont-engine-batch-logits-fnv64 eng 0)))
                        (check r0 => (c-kont-engine-batch-logits-fnv64 eng 1))
                        (check r0 => (c-kont-engine-batch-logits-fnv64 eng 2))
                        (check r0 => (c-kont-engine-batch-logits-fnv64 eng 3))
                        r0)
                      (begin
                        (c-kont-batch-reset bctx)
                        (for-each (lambda (sq) (c-kont-batch-push-unmasked bctx sq p tok)) s4)
                        (check (c-kont-engine-batch-exec eng bctx 1 1) => 4)
                        (lp (fx+ p 1) (c-kont-batch-result-token bctx 0)))))))
          (check h1 => h4)
          h1))
      (lambda ()
        (emmu-seq-release-all! s1)
        (for-each emmu-seq-release-all! s4)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (emmu-arena-live-blocks arena) => 0)
        (emmu-arena-destroy! arena)))))

(def tier1-hot-slab-exec-and-cross-host-transfer-test
  (test-suite "Phase 23: Live Tier-1 Hot-Slab Execution, Metal NoCopy & Cross-Host Bit-31 Transfer"
    (test-case "1. Live CPU MoE Tier-1 hot-slab dispatch (0-ULP) + Apple Metal NoCopy verification"
      (let* ((tmp-dir (path-expand (string-append "kont-p23-exec-" (number->string (getpid)))
                                   (or (getenv "TMPDIR" #f) "/tmp")))
             (gguf    (path-expand "moe-p23.gguf" tmp-dir)))
        (create-directory* tmp-dir)
        (dynamic-wind
          void
          (lambda ()
            (%write-moe-gguf! gguf)
            (let* ((model (c-kont-model-load gguf "gguf" "auto" 16))
                   (mib   1048576)
                   (h     (c4-model-lazy-attach-stratum! model ExecLeafE3. (* 48 mib) 0 1 1)))
              (dynamic-wind
                void
                (lambda ()
                  (check (c4-lazy-handle-bootstrap-floor! h) => 1)
                  ;; Baseline cold-mmap execution (hot_pool_slots == 0 -> hot_pool_dispatch_hits == 0!)
                  (let ((ref-cpu (%run-b1-and-b4 "cpu" model 3))
                        (ref-mtl (and (fx= (c-kont-metal-available) 1)
                                      (%run-b1-and-b4 "metal" model 3))))
                    (check (hash-get (c4-lazy-handle-telemetry h) "hot_pool_dispatch_hits") => 0)
                    ;; Allocate Tier-1 AMX lane headroom covering all 4 experts & promote active Zipfian experts!
                    (check (c4-lazy-handle-alloc-overclock! h +oc-lane-amx-pretrans+ (* 12 mib)) => #t)
                    (check (> (c4-lazy-handle-sync-hot-pool! h) 0) => #t)
                    (check (c4-lazy-handle-verify-hot-pool-0ulp? h) => #t)
                    ;; Every promoted Tier-1 slab on layer 0 MUST pass hardware Metal `newBufferWithBytesNoCopy:`!
                    (let ((nocopy-ok 0))
                      (for-each
                        (lambda (eid)
                          (when (c4-lazy-handle-in-hot-pool? h eid)
                            (check (c4-lazy-handle-hot-slab-metal-nocopy? h eid) => #t)
                            (set! nocopy-ok (fx+ nocopy-ok 1))))
                        '(floor-e0 exp-e1 exp-e2 exp-e3))
                      (check (> nocopy-ok 0) => #t))
                    ;; Live CPU MoE inference MUST now execute straight from Tier-1 hot slabs
                    ;; (`hot_pool_dispatch_hits > 0`) with 0-ULP IDENTICAL FNV-64 logits!
                    (check (%run-b1-and-b4 "cpu" model 3) => ref-cpu)
                    (check (> (hash-get (c4-lazy-handle-telemetry h) "hot_pool_dispatch_hits") 0) => #t)
                    ;; Apple Metal B=1 == B=4 remains bit-exact 0-ULP!
                    (when ref-mtl
                      (check (%run-b1-and-b4 "metal" model 3) => ref-mtl))))
                (lambda ()
                  (c4-lazy-handle-destroy! h)
                  (c-kont-model-destroy model)))))
          (lambda ()
            (when (file-exists? gguf) (delete-file gguf))
            (when (file-exists? tmp-dir) (delete-directory tmp-dir))))))

    (test-case "2. Live 2-Node Cross-Host Bit-31 Raw-Slab Streaming -> Remote Tier-1 Hot-Slab Exec (0-ULP)"
      (let* ((tmp-dir (path-expand (string-append "kont-p23-net-" (number->string (getpid)))
                                   (or (getenv "TMPDIR" #f) "/tmp")))
             (gguf    (path-expand "moe-p23-net.gguf" tmp-dir))
             (expire  (+ (current-time-seconds) 3600))
             (rks     (make-memory-keystore %p23-pass))
             (rdid    (Keystore-generate-key! rks))
             (rcap    (open-capability-context ":memory:" rks)))
        (create-directory* tmp-dir)
        (dynamic-wind
          void
          (lambda ()
            (%write-moe-gguf! gguf)
            (let-values (((_ak _ac a-did a-host) (%make-node-host rcap rdid expire))
                         ((_bk _bc b-did b-host) (%make-node-host rcap rdid expire)))
              (let* ((b-ah      (ensemble-host-actor-host b-host))
                     (b-addr    (ensemble-host-listen! b-host (InetAddress localhost4 0)))
                     (b-daddrs  (ensemble-host-listen-data! b-host (InetAddress localhost4 0) 2))
                     (reasm     (new-expert-raw-slab-reassembler))
                     (rx-box    (box '()))
                     (rx-done   (make-completion 'p23-net-done))
                     (rx-rdy    (make-completion 'p23-net-rdy))
                     (stop?     (make-atomic-fxbox 0))
                     (rx-th
                      (spawn/name 'p23-raw-slab-rx
                        (lambda ()
                          (parameterize ((current-actor-host b-ah))
                            (ActorHost-register! b-ah "expert-raw-rx")
                            (completion-try-post! rx-rdy #t)
                            (let lp ()
                              (when (fx= (atomic-fxbox-ref stop? (memory-order acquire)) 0)
                                (let ((msg (thread-receive 0.05 #f)))
                                  (when (and msg (raw-slab-message? msg))
                                    (let ((done (expert-raw-slab-ingest! reasm msg)))
                                      (when done
                                        (set-box! rx-box (cons done (unbox rx-box)))
                                        (when (fx>= (length (unbox rx-box)) 4)
                                          (completion-try-post! rx-done #t)))))
                                  (lp))))))))
                     (_rdy      (completion-wait! rx-rdy))
                     (_c0       (ensemble-host-connect! a-host b-did (list b-addr)))
                     (_cd       (ensemble-host-connect-data! a-host b-did b-daddrs))
                     (mib       1048576)
                     ;; Independent model instances for physical Node A and physical Node B!
                     (model-a   (c-kont-model-load gguf "gguf" "auto" 16))
                     (model-b   (c-kont-model-load gguf "gguf" "auto" 16))
                     (h-a       (c4-model-lazy-attach-stratum! model-a ExecLeafE3. (* 48 mib) 0 1 1))
                     (h-b       (c4-model-lazy-attach-stratum! model-b ExecLeafE3. (* 48 mib) 0 1 1)))
                (dynamic-wind
                  void
                  (lambda ()
                    (check (c4-lazy-handle-bootstrap-floor! h-a) => 1)
                    (check (c4-lazy-handle-bootstrap-floor! h-b) => 1)
                    ;; Give Node B Tier-1 AMX headroom to receive all 4 layer-0 experts straight into Tier-1!
                    (check (c4-lazy-handle-alloc-overclock! h-b +oc-lane-amx-pretrans+ (* 12 mib)) => #t)
                    ;; Out-of-bounds synthetic chunk MUST be rejected fail-closed (Lean Thm 22)!
                    (let ((bad-msg (vector 'kont-raw-slab a-did "exp-slab:m:0:1:100:64:2:abcd" 1 5 (make-u8vector 64 0))))
                      (check (expert-raw-slab-ingest! reasm bad-msg) => #f)
                      (check (cdr (assq 'chunks-rejected (expert-raw-slab-reassembler-stats reasm))) => 1))
                    ;; Stream ALL 4 layer-0 experts from Node A -> Node B over real encrypted mTLS
                    ;; striped Bit-31 raw-slab data lanes (`64 KiB` chunks = 12 chunks per 768 KiB expert)!
                    (let ((ref-a (%run-b1-and-b4 "cpu" model-a 3)))
                      (for-each
                        (lambda (eid)
                          (let-values (((tot fnv nch)
                                        (expert-raw-slab-send!
                                          a-host b-did "expert-raw-rx" "qwen4-p23" h-a eid)))
                            (check (> tot (* 512 1024)) => #t)
                            (check (> nch 4) => #t)
                            (check (> fnv 0) => #t)))
                        '(floor-e0 exp-e1 exp-e2 exp-e3))
                      ;; Wait for Node B to reassemble all 4 experts across striped mTLS data lanes!
                      (check (completion-wait! rx-done) => #t)
                      (let ((items (unbox rx-box))
                            (eid-of (lambda (e)
                                      (case e ((0) 'floor-e0) ((1) 'exp-e1) ((2) 'exp-e2) (else 'exp-e3)))))
                        (check (length items) => 4)
                        ;; Single-bit tamper on a copy of one reassembled slab MUST fail closed (`rc == 0`)!
                        (let* ((sample (car items))
                               (bad-u8 (u8vector-copy (vector-ref sample 5)))
                               (bad-v  (vector (vector-ref sample 0) (vector-ref sample 1)
                                               (vector-ref sample 2) (vector-ref sample 3)
                                               (vector-ref sample 4) bad-u8)))
                          (u8vector-set! bad-u8 128 (fxxor (u8vector-ref bad-u8 128) 1))
                          (check (expert-raw-slab-import! bad-v h-b (eid-of (vector-ref sample 2))) => 0))
                        ;; Import all 4 untampered reassembled slabs straight into Node B's Tier-1 AMX hot pool!
                        (for-each
                          (lambda (av)
                            (let ((eid (eid-of (vector-ref av 2))))
                              (check (expert-raw-slab-import! av h-b eid) => 2)
                              (check (c4-lazy-handle-in-hot-pool? h-b eid) => #t)
                              (check (c4-lazy-handle-hot-slab-metal-nocopy? h-b eid) => #t)))
                          items)
                        (check (c4-lazy-handle-verify-hot-pool-0ulp? h-b) => #t)
                        ;; Run live CPU MoE inference on Node B: MUST hit transferred Tier-1 hot slabs
                        ;; (`hot_pool_dispatch_hits > 0`) AND match Node A's FNV-64 logits 0-ULP!
                        (check (%run-b1-and-b4 "cpu" model-b 3) => ref-a)
                        (check (> (hash-get (c4-lazy-handle-telemetry h-b) "hot_pool_dispatch_hits") 0) => #t))))
                  (lambda ()
                    (atomic-fxbox-set! stop? 1 (memory-order release))
                    (with-catch void (lambda () (thread-join! rx-th)))
                    (c4-lazy-handle-destroy! h-a)
                    (c4-lazy-handle-destroy! h-b)
                    (c-kont-model-destroy model-a)
                    (c-kont-model-destroy model-b)
                    (ensemble-host-close! a-host)
                    (ensemble-host-close! b-host))))))
          (lambda ()
            (when (file-exists? gguf) (delete-file gguf))
            (when (file-exists? tmp-dir) (delete-directory tmp-dir))))))))
