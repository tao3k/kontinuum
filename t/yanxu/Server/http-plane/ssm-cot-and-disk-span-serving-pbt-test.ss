;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage II Multi-VP (`-:p4`) Live Server Dataplane PBT for:
;;;   - S2S-1: Live Hybrid-SSM (`decoupled=1`) Turn-1 pre-`<think>` O(1) SSM snapshot
;;;            capture -> Turn-Boundary `finish-req!` Body-compaction replay ->
;;;            Turn-2 `admit-req!` 100% Prompt+Body1 hit (`decoupled-full-hit?`) with
;;;            `0-ULP` bit-exact equivalence to clean `Prompt++Body1` and
;;;            `kontinuum_meta.thinking.ssm_cot_clean_replayed = #t`.
;;;   - S2S-2: Live `admit-req!` RoPE-safe delimiter-absorbed BPE boundary resync
;;;            with absorbed delimiter retracted in `block-isolated-kv-layout` and
;;;            per-request `kontinuum_meta.thinking` VPA observability.
;;;   - S2S-3: Live `kv-disk-store` persist + cold hydrate restoring archived `<think>`
;;;            spans (`0` zombie resurrection) and fail-closed rejection on tampered
;;;            sidecar checksum (`0` slab leaks).

(import :std/test
        :std/sync/atomic
        :std/misc/process
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/cot-span-sidecar
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/inference-engine/ssm-cot-clean-checkpoint
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/wire/spec-prefix-admission
        :tao3k/kontinuum/server/wire/spec-decode-step
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/think-convergence-plane
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/cot-virtual-prefix-plane
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/rollback-engine)

(export ssm-cot-and-disk-span-serving-pbt-test)

(def (%make-test-server name m eng akv rad tpb bpb)
  (make-server-state
    name m #f (vector) akv eng #f #f rad
    16 256 128 bpb tpb 32
    (make-hash-table) (make-hash-table)
    (create-fact-store) (create-graph-kv-store) #f
    (make-completion-fifo-gate 's2s-q) #f '()
    (make-atomic-fxbox 0) (make-atomic-fxbox 1)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    "audit" "pure-scheme" #t 1
    '() '() (make-atomic-fxbox 0) #f -1 #f
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))

(def (%make-test-req (rid : :string) (pvec : :vector) (sid : :string))
  (let ((plen (vector-length pvec)))
    (make-gen-req
      rid pvec plen 112233445 "1:0:1:8"
      32 #f '() #f '() sid 60000 #f 1 0 #f #f
      (make-atomic-fxbox 0)
      #f #f #f #f #f -1 -1 '() 0 0 plen '() #f 0 #f #f 0.0 0 0 '() #f
      6 4 1500 #f #f
      0 0 0 0 0 2000 0 0 0.0 0 0
      0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0 0.0 0.0 0.0 0
      #f #f 'keep 0 0 0 '() 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
      '() 0 (make-atomic-fxbox 0) (make-mutex 's2s-finv) '() 0
      (make-completion-fifo-gate 's2s-ev) #f '() #f
      (default-kv-scope "1:0:1:8") ""
      0 #f #f #f
      #f 0 #f 0 #f '#() 0 #f)))

(def (%run-toks! m seq start-pos toks)
  (let ((nl (model-n-layers m)))
    (let lp ((xs toks) (p start-pos) (lt -1) (lf 0))
      (if (null? xs)
        (values lt lf)
        (let-values (((nt _lg fnv) (forward-row-step! m seq p (car xs) #f #t 0 nl #f)))
          (lp (cdr xs) (fx+ p 1) nt fnv))))))

(def ssm-cot-and-disk-span-serving-pbt-test
  (test-suite "Stage II Live Server Hybrid-SSM CoT Checkpoint, BPE Resync & Disk Span Persistence PBT"

    (test-case "S2S-1: Live Hybrid-SSM server Turn-1 checkpoint + Turn-Boundary compaction gives 100% Turn-2 reuse and 0-ULP clean equivalence"
      (reset-thinking-convergence-plane-metrics!)
      (reset-cot-vpa-plane-metrics!)
      (let* ((tpb 8)
             (m (model-create-hybrid-ssm 4 16 2 1 0 2 4 4 3 "SGSG" 4 2 24 0 96 tpb 20262911)))
        (model-set-ssm-pool-config! m 0 1)
        (let* ((bpb (model-prop m 'hybrid-slab-bytes))
               (ssm-sb (model-ssm-pool-slot-bytes m))
               (akv (emmu-arena-create 128 bpb))
               (_ap (emmu-arena-attach-ssm-pool! akv 32 ssm-sb))
               (eng (engine-create "cpu-scheme" m akv 16 256))
               (rad (radix-create akv 64))
               (st  (%make-test-server "ssm-live-test" m eng akv rad tpb bpb))
               (prompt-toks '(3 7 11 15 19 23 27 31 35 39))
               (think-toks  '(51 55 59 63 67 71))
               (body1-toks  '(4 8 12 16))
               (turn2-toks  '(20 24 28))
               (prompt-vec  (list->vector prompt-toks))
               ;; Clean reference: Prompt(10) ++ Body1(4) ++ Turn2(3)
               (seq-ref (emmu-seq-create akv 16)))
          (%run-toks! m seq-ref 0 prompt-toks)
          (%run-toks! m seq-ref 10 body1-toks)
          (let-values (((ref-tok ref-fnv) (%run-toks! m seq-ref 14 turn2-toks)))
            ;; Turn 1 request on live Hybrid-SSM server
            (let* ((r1 (%make-test-req "ssm-r1" prompt-vec "sess-ssm-1"))
                   (gov (resolve-req-thinking-governance
                          (hash ("thinking_retract_policy" "turn-boundary")
                                ("isolate_thinking_kv" #t))
                          #t 16)))
              (attach-req-thinking-governance! "ssm-r1" gov #f)
              (admit-req! st r1)
              (using (r r1 :- gen-req)
                (%run-toks! m r.seq 0 prompt-toks)
                (set! r.prefill-pos 10)
                (set! r.in-thinking? #t)
                ;; First think token opens span & captures O(1) pre-<think> SSM snapshot via dfa-tools!
                (req-thinking-channel-on-token! st r1 (car think-toks) #f)
                (%run-toks! m r.seq 10 think-toks)
                (set! r.thinking-tokens-used (length think-toks))
                (set! r.in-thinking? #f)
                (req-thinking-governance-on-closed! "ssm-r1" 16 #f)
                (%run-toks! m r.seq 16 body1-toks)
                (set! r.gen-ids (reverse (append think-toks body1-toks))))
              ;; Turn-Boundary Pin inside finish-req! replays ONLY Body1 on clean SSM snapshot!
              (finish-req! st r1 'stop)
              (let ((pm (cot-vpa-plane-metrics-hash)))
                (check (hash-ref pm "ssm_pre_think_snapshots_captured" 0) => 1)
                (check (hash-ref pm "ssm_cot_clean_replays" 0) => 1)
                (check (hash-ref pm "ssm_cot_body_toks_replayed" 0) => 4)))
            ;; Turn 2 from unmodified client (Prompt ++ Body1 ++ Turn2): 100% Prompt+Body1 hit!
            (let* ((t2-vec (list->vector (append prompt-toks body1-toks turn2-toks)))
                   (r2 (%make-test-req "ssm-r2" t2-vec "sess-ssm-1")))
              (admit-req! st r2)
              (using (r r2 :- gen-req)
                (check r.ttl-hit? => #t)
                (check r.prefill-pos => 14)
                (check r.ttl-cached => 14)
                (let-values (((t2-tok t2-fnv) (%run-toks! m r.seq 14 turn2-toks)))
                  (check t2-tok => ref-tok)
                  (check t2-fnv => ref-fnv))
                (emmu-seq-release-all! r.seq)))
            ;; Cleanup pinned session & radix entries
            (sweep-expired-sessions! st #t #t))
          (emmu-seq-release-all! seq-ref)
          (check (emmu-arena-live-blocks akv) => 0)
          (check (emmu-arena-live-blocks (emmu-slab-arena-ssm-pool akv)) => 0)
          (emmu-arena-destroy! akv))))

    (test-case "S2S-2: Live admit-req! BPE delimiter-absorbed resync retracts seam delimiter and surfaces per-request kontinuum_meta.thinking"
      (reset-thinking-convergence-plane-metrics!)
      (reset-cot-vpa-plane-metrics!)
      (let* ((nl 2) (hdim 32) (vsz 64) (tpb 8)
             (m   (model-create-gqa-moe nl hdim 4 2 1 4 2 16 16 vsz tpb 20262922))
             (bpb (max 1024 (model-kv-block-bytes m)))
             (akv (emmu-arena-create 128 bpb))
             (eng (engine-create "cpu-scheme" m akv 16 256))
             (rad (radix-create akv 64))
             (st  (%make-test-server "bpe-resync-live" m eng akv rad tpb bpb))
             (delim-nl 62)
             ;; Turn-1 physical: Prefix[0..4), <think>[4..8), Delim[8..9), Body1[9..21) (len=21)
             (phys-t1 '#(5 7 11 13  51 52 53 54  62  20 21 22 23 24 25 26 27 28 29 30 31))
             ;; Unmodified client strips <think> AND trailing \n delimiter 62:
             (virt-t2 '#(5 7 11 13  20 21 22 23 24 25 26 27 28 29 30 31  41 42 43 44)))
        (spec-vpa-set-extra-delimiter-ids! (list delim-nl))
        (let ((s1 (emmu-seq-create akv 16)))
          (%run-toks! m s1 0 (vector->list phys-t1))
          (let ((lay (create-block-isolated-kv-layout 4 '() audit-view?: #f)))
            (block-isolated-begin-think-span! lay 4)
            (block-isolated-close-think-span! lay 8)
            (block-isolated-archive-think-span! lay)
            (attach-seq-block-isolated-layout! s1 lay))
          (let ((now (now-ms)))
            (radix-insert! rad 777 (emmu-seq-block-at s1 0) now)
            (radix-pin-ttl! rad 777 now 60000)
            (hash-put! (server-state-session-seqs st) "sess-bpe-1"
                       (make-hbm-pinned-session s1 phys-t1 777 (+ now 60000) "1:0:1:8" now
                                                (emmu-seq-block-count s1) 0 (default-kv-scope "1:0:1:8"))))
          (let ((r2 (%make-test-req "bpe-r2" virt-t2 "sess-bpe-1")))
            (admit-req! st r2)
            (using (r r2 :- gen-req)
              (check r.ttl-hit? => #t)
              (check r.prefill-pos => 21)
              (check r.ttl-cached => 16)
              ;; Absorbed delimiter token at physical pos 8 MUST be retracted (0 ghost bleed)!
              (let ((rlay (seq-block-isolated-layout r.seq)))
                (check (block-isolated-kv-layout? rlay) => #t)
                (check (block-isolated-allows-key? rlay 21 8) => #f)
                (check (block-isolated-allows-key? rlay 21 9) => #t))
              (let* ((vmeta (spec-vpa-take-req-meta-alist! "bpe-r2"))
                     (full-info (append vmeta
                                  '((ttl-hit? . #t) (ttl-cached . 16) (global-spine-hit? . #f)
                                    (spec-w . 0) (spec-branches . 0) (adaptive-cutoff . 0)
                                    (spec-drafted . 0) (spec-accepted . 0) (spec-passes . 0)
                                    (spec-tree-hits . 0) (spec-throttled . 0)
                                    (spec-propose-us . 0.0) (spec-propose-calls . 0)
                                    (verify-logits? . #f) (logits-chain . 0) (n-gen . 4)
                                    (receipt-obj . #f) (queue-wait-ms . 0.0) (prefill-ms . 0.0)
                                    (decode-ms . 0.0) (pin-ms . 0.0) (spec-verify-ms . 0.0)
                                    (gpu-active-ms . 0.0) (gpu-union-ms . 0.0) (gpu-gap-ms . 0.0)
                                    (gpu-cmds . 0) (cpu-sched-ms . 0.0) (peak-slabs . 3))))
                     (meta (build-kont-response-meta full-info 20 #f 0.0))
                     (tm (hash-ref meta "thinking")))
                (check (hash-ref tm "virtual_prefix_hit" #f) => #t)
                (check (hash-ref tm "virtual_prefix_bpe_resynced" #f) => #t)
                (check (hash-ref tm "virtual_prefix_skipped_think_tokens" 0) => 5))
              (detach-seq-block-isolated-layout! r.seq)
              (emmu-seq-release-all! r.seq)))
          (detach-seq-block-isolated-layout! s1)
          (sweep-expired-sessions! st #t #t))
        (check (emmu-arena-live-blocks akv) => 0)
        (emmu-arena-destroy! akv)))

    (test-case "S2S-3: Live kv-disk-store persist+hydrate restores archived <think> spans and fails closed on tampered sidecar"
      (let* ((nl 2) (hdim 32) (vsz 64) (tpb 8)
             (m   (model-create-gqa-moe nl hdim 4 2 1 4 2 16 16 vsz tpb 20262933))
             (bpb (max 1024 (model-kv-block-bytes m)))
             (akv (emmu-arena-create 128 bpb))
             (eng (engine-create "cpu-scheme" m akv 16 256))
             (rad (radix-create akv 64))
             (st  (%make-test-server "disk-span-live" m eng akv rad tpb bpb))
             (tmp-dir (string-append "/tmp/kont-disk-span-srv-"
                                     (number->string (inexact->exact (floor (* (##current-time-point) 1000.0))))))
             ;; 24 tokens = 3 full blocks (tpb=8), archived <think> at [4..8)
             (pvec '#(1 2 3 4  51 52 53 54  11 12 13 14 15 16 17 18  21 22 23 24 25 26 27 28))
             (qvec '#(1 2 3 4  51 52 53 54  11 12 13 14 15 16 17 18  21 22 23 24 25 26 27 28  31))
             (skey "tenant-disk-alpha"))
        (dynamic-wind
          void
          (lambda ()
            (check (configure-kv-disk-store! st tmp-dir 64 #f) => #t)
            (let ((s1 (emmu-seq-create akv 16)))
              (%run-toks! m s1 0 (vector->list pvec))
              (let ((lay (create-block-isolated-kv-layout 4 '() audit-view?: #f)))
                (block-isolated-begin-think-span! lay 4)
                (block-isolated-close-think-span! lay 8)
                (block-isolated-archive-think-span! lay)
                (attach-seq-block-isolated-layout! s1 lay))
              (check (fx>= (kv-disk-persist-prefix! s1 pvec 24 skey) 3) => #t)
              (detach-seq-block-isolated-layout! s1)
              (emmu-seq-release-all! s1))
            ;; Cold hydrate MUST restore archived <think> span [4..8) -> 0 zombie bleed!
            (let-values (((hseq hblks _hms) (kv-disk-restore-prefix! akv 16 qvec 25 skey)))
              (check (emmu-seq? hseq) => #t)
              (check hblks => 3)
              (let ((hlay (seq-block-isolated-layout hseq)))
                (check (block-isolated-kv-layout? hlay) => #t)
                (check (block-isolated-retracted-think-spans hlay) => '((4 . 8)))
                (check (block-isolated-allows-key? hlay 24 5) => #f))
              (detach-seq-block-isolated-layout! hseq)
              (emmu-seq-release-all! hseq))
            ;; Corrupt every .spans file in tmp-dir/cot-spans -> hydrate MUST fail closed!
            (let* ((sdir (string-append tmp-dir "/cot-spans"))
                   (files (directory-files sdir)))
              (check (pair? files) => #t)
              (for-each
                (lambda (f)
                  (call-with-output-file (string-append sdir "/" f)
                    (lambda (p) (display "(\"KONT-COT-SPANS-V1\" 24 1 \"deadbeefdeadbeef\" ((4 . 8)))" p))))
                files))
            (let-values (((bad-seq bad-blks _bms) (kv-disk-restore-prefix! akv 16 qvec 25 skey)))
              (check bad-seq => #f)
              (check bad-blks => 0)
              (let ((cs (hash-ref (kv-disk-store-metrics) "cot_span_sidecar")))
                (check (fx>= (hash-ref cs "corrupt_rejects" 0) 1) => #t)))
            (check (emmu-arena-live-blocks akv) => 0))
          (lambda ()
            (shutdown-kv-disk-store!)
            (emmu-arena-destroy! akv)
            (with-catch void (lambda () (run-process ["rm" "-rf" tmp-dir])))))))))
