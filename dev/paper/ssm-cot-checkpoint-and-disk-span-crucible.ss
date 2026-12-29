;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Neural Crucible for Hybrid-SSM Pre-`<think>` Clean-State Checkpointing,
;;; RoPE-Safe Delimiter-Absorbed BPE Boundary Resync, and Domain-Fenced Disk CoT
;;; Span Sidecar Integrity (`< 140` LOC):
;;;   - SSM-CoT-1: Live 4-layer `SGSG` Hybrid-SSM-MoE (`decoupled=1`, non-aligned
;;;                Prompt=10, `<think>`=6, Body1=4): proves naive KV-only masking
;;;                diverges on Turn 2 while `ssm-cot-build-clean-turn-boundary-seq!`
;;;                achieves `0-ULP` bit-exact equivalence (`clean-fnv == ref-fnv`)
;;;                and `G_SsmCotReuse = (10+6+4)/4 = 5.0x`!
;;;   - VPA-BPE-1: RoPE-safe delimiter-absorbed BPE boundary resync (`>= 4` matches)
;;;                with expanded retracted span `((10 . 17))` and fail-closed reject
;;;                on non-delimiter tokens.
;;;   - DISK-SPAN-1: Domain-fenced FNV-64 disk sidecar round-trip, tenant isolation,
;;;                  and fail-closed `'corrupt` rejection on tampered checksum.
;;;   - SSM-DISK-RECERT: Selective `1/5` `LeanPoo.FFI` `closePending` recertification.

(import :std/misc/process
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
        :tao3k/kontinuum/runtime/inference-engine/virtual-prefix-cot-align
        :tao3k/kontinuum/runtime/inference-engine/ssm-cot-clean-checkpoint
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/cot-span-sidecar)

(export run-live-ssm-cot-checkpoint-and-disk-span-crucible!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%step-seq! m seq pos toks)
  (let ((nl (model-n-layers m)))
    (let lp ((xs toks) (p pos) (lt -1) (lf 0))
      (if (null? xs)
        (values lt lf)
        (let-values (((nt _lg fnv) (forward-row-step! m seq p (car xs) #f #t 0 nl #f)))
          (lp (cdr xs) (fx+ p 1) nt fnv))))))

(def (%verify-live-hybrid-ssm-clean-checkpoint!)
  (let* ((tpb 8)
         (m (model-create-hybrid-ssm 4 16 2 1 0 2 4 4 3 "SGSG" 4 2 24 0 96 tpb 20262941)))
    (model-set-ssm-pool-config! m 0 1)
    (let* ((bpb (model-prop m 'hybrid-slab-bytes))
           (ssm-sb (model-ssm-pool-slot-bytes m))
           (arena (emmu-arena-create 64 bpb)))
      (emmu-arena-attach-ssm-pool! arena 16 ssm-sb)
      (let* ((prompt '(3 7 11 15 19 23 27 31 35 39))
             (think  '(51 55 59 63 67 71))
             (body1  '(4 8 12 16))
             (turn2  '(20 24 28))
             (pvec   (list->vector prompt))
             (sref   (emmu-seq-create arena 16))
             (slive  (emmu-seq-create arena 16)))
        (try
          (%step-seq! m sref 0 prompt)
          (%step-seq! m sref 10 body1)
          (let-values (((rtok rfnv) (%step-seq! m sref 14 turn2)))
            (%step-seq! m slive 0 prompt)
            (let ((snap (ssm-cot-capture-pre-think-snapshot m slive 10)))
              (%step-seq! m slive 10 think)
              (%step-seq! m slive 16 body1)
              (let ((staint (emmu-seq-fork slive)))
                (let-values (((_tt tfnv) (%step-seq! m staint 20 turn2)))
                  (emmu-seq-release-all! staint)
                  (let-values (((cseq cpvec replayed)
                                (ssm-cot-build-clean-turn-boundary-seq! m slive pvec body1 snap)))
                    (let-values (((ctok cfnv) (%step-seq! m cseq 14 turn2)))
                      (emmu-seq-release-all! cseq)
                      (let ((ok? (and (ssm-cot-pre-think-snapshot? snap)
                                      (not (= tfnv rfnv))
                                      (fx= replayed 4)
                                      (equal? (vector->list cpvec) (append prompt body1))
                                      (fx= ctok rtok)
                                      (= cfnv rfnv)))
                            (gain (/ (exact->inexact (+ (length prompt) (length think) (length body1)))
                                     (exact->inexact (max 1 replayed)))))
                        (values ok? gain))))))))
          (finally
            (emmu-seq-release-all! sref)
            (emmu-seq-release-all! slive)
            (emmu-arena-destroy! arena)))))))

(def (%verify-bpe-resync-and-disk-sidecar!)
  (let* ((delim 99)
         (p '(1 2 3 4 5 6 7 8 9 10))
         (t '(50 51 52 53 54 55))
         (b '(21 22 23 24 25 26))
         (phys (list->vector (append p t (list delim) b)))
         (virt (list->vector (append p b)))
         (spans '((10 . 16))))
    (let-values (((ok? mv mp sk le _pv rs? exp)
                  (virtual-prefix-align-with-delimiter-resync phys spans virt 64 (list delim) 4))
                 ((bad? _mv2 _mp2 _sk2 _le2 _pv2 _rs2 _e2)
                  (virtual-prefix-align-with-delimiter-resync phys spans virt 64 '(88) 4)))
      (let* ((tdir (string-append "/tmp/kont-paper-disk-span-"
                                  (number->string (inexact->exact (floor (* (##current-time-point) 1000.0))))))
             (u32 (u32vector 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16))
             (dom "paper-ssm-crucible|cpu|fp32|tenant-a"))
        (dynamic-wind
          void
          (lambda ()
            (let* ((nw (kv-disk-persist-cot-spans! tdir dom u32 16 '((4 . 8))))
                   (rd (kv-disk-load-cot-spans tdir dom u32 16))
                   (iso (kv-disk-load-cot-spans tdir "paper-ssm-crucible|cpu|fp32|tenant-b" u32 16))
                   (path (kv-disk-cot-span-path tdir dom u32 16)))
              (call-with-output-file path
                (lambda (pt) (display "(\"KONT-COT-SPANS-V1\" 16 1 \"0000000000000000\" ((4 . 8)))" pt)))
              (let ((tam (kv-disk-load-cot-spans tdir dom u32 16)))
                (and ok? rs? (not bad?)
                     (fx= mv 16) (fx= mp 23) (fx= sk 7) (fx= le 17)
                     (equal? exp '((10 . 17)))
                     (fx= nw 1) (equal? rd '((4 . 8))) (null? iso) (eq? tam 'corrupt)))))
          (lambda () (with-catch void (lambda () (run-process ["rm" "-rf" tdir])))))))))

(def (run-live-ssm-cot-checkpoint-and-disk-span-crucible!)
  (let-values (((ssm-ok? gain) (%verify-live-hybrid-ssm-clean-checkpoint!)))
    (let* ((bpe-disk-ok? (%verify-bpe-resync-and-disk-sidecar!))
           (obls  (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
           (pmask (formal-proof-kernel-pending-mask obls #b00100))
           (cmask (formal-proof-kernel-close-pending-mask #b11111 #b11111 pmask pmask)))
      (values (and ssm-ok? bpe-disk-ok? (fx= pmask #b00100) (fx= cmask #b11111)) gain pmask))))
