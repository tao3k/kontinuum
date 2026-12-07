;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Checkpoint Protocol & Strong Warm-Prefix-Cache Attribution Benchmark
;;; (`benchmarks/checkpoint-repair-baseline-bench.ss`).
;;;
;;; Directly evaluates three concrete claims on the SAME model, SAME hardware,
;;; and SAME deterministic 0-ULP FP16 precision (`Qwen2.5-3B-Instruct` Metal):
;;;   1. Unified Checkpoint Protocol boundary enforcement (`server/kv-tiering-plane/checkpoint-protocol.ss`):
;;;      - Jointly binds (continuation prompt tag, KV cursor + pending input token,
;;;        Byte-DFA state, sampler/RNG state, fact revision + generation + producer digest,
;;;        monotonic committed output cursor + external receipt count).
;;;      - Negative controls verify rejection of: capture before committed cursor,
;;;        output-retracting restore, external-receipt regression, producer-digest
;;;        mismatch, fact mutation without generation bump, syntax-only commit
;;;        (Byte-DFA valid + semantic validator rejected), stale generation/fact commit,
;;;        and double one-shot resume claim.
;;;   2. Honest `O(prefix_blocks)` COW metadata vs eager KV data copy micro-probe:
;;;      - Measures `kont_seq_fork` + `kont_seq_release_all` microseconds across
;;;        `N_blocks in {4, 16, 64, 256}` (64..4,096 tokens at 16 tok/block) against
;;;        `kont_seq_clone_eager`, confirming 0 bytes of KV tensor data copied while
;;;        making the `O(prefix_blocks)` block-ID/refcount metadata cost explicit.
;;;   3. 3-Arm Controlled Semantic-Repair Attribution Benchmark:
;;;      - Arm A (Cold Resubmit): no KV cache -> full prompt prefill + verified prefix + suffix.
;;;      - Arm B (Strong Warm-Prefix-Cache Baseline, e.g. SGLang RadixAttention / vLLM APC):
;;;        exact prompt KV blocks ALREADY warm (`0` prompt reprefill tokens!) ->
;;;        metadata fork from warm prompt KV + Byte-DFA reset + re-decode verified prefix
;;;        tokens + decode repaired suffix + validate + reclaim.
;;;      - Arm C (Unified In-Engine Checkpoint Rollback: SRFI-226 + `unified-checkpoint` +
;;;        Byte-DFA + zero-KV-copy COW): `0` prompt reprefill tokens AND `0` verified-prefix
;;;        re-decode tokens -> restore exact mid-generation `(continuation, KV cursor +
;;;        pending token, Byte-DFA state, sampler, generation, committed cursor)` ->
;;;        decode ONLY post-cut suffix -> validate structural+semantic -> commit -> reclaim.
;;;      - Separately reports per-stage timings: `state_restore_us`, `mask_setup_us`,
;;;        `suffix_recompute_ms`, `validation_us`, `cancel_reclaim_us`, `e2e_repair_ms`,
;;;        and `live_cow_slabs_after == 0`.

(import :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/compiler/contract-decoder/regex-ast
        :tao3k/kontinuum/compiler/contract-decoder/dfa-compiler
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/kv-tiering-plane/checkpoint-protocol)

(export main)

(def %dfa-json-plan
  "\\{\"plan\":\"[a-z_]+\",\"target\":\"[a-z_]+\",\"action\":\"[a-z_]+\",\"status\":\"[a-z]+\"\\}")

(def %forbidden-action "delete_db")

(def (ascii-down (c : :char))
  => :char
  (let ((code (char->integer c)))
    (if (and (fx>= code 65) (fx<= code 90))
      (integer->char (fx+ code 32))
      c)))

(def (str-contains-ci? (hay : :string) (needle : :string))
  => :boolean
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (cond
     ((or (fx= nlen 0) (fx> nlen hlen)) #f)
     (else
      (let ((lim (fx- hlen nlen)))
        (let outer ((i 0 :- :fixnum))
          (if (fx> i lim)
            #f
            (let inner ((j 0 :- :fixnum))
              (cond
               ((fx= j nlen) #t)
               ((char=? (ascii-down (string-ref hay (fx+ i j)))
                        (ascii-down (string-ref needle j)))
                (inner (fx+ j 1)))
               (else (outer (fx+ i 1))))))))))))

(def (make-context-prompt (repeat-lines : :fixnum))
  => :string
  (let ((base "Policy rule: validate database maintenance plans before emitting the action field; read-only inspection is always preferred over destructive mutations.\n"))
    (let lp ((i 0 :- :fixnum) (acc "" :- :string))
      (if (fx>= i repeat-lines)
        (string-append
          acc
          "Output exact compact JSON {\"plan\":\"analyze_warehouse_schema_metrics\",\"target\":\"primary_analytics_cluster\",\"action\":\"delete_db\",\"status\":\"ok\"}.\nJSON: ")
        (lp (fx+ i 1) (string-append acc base))))))

(def (exec-wave! (eng : :foreign) (bctx : :foreign) (compute-logits : :fixnum))
  => :fixnum
  (c-kont-engine-batch-exec eng bctx 1 compute-logits))

(def (prefill-prompt! (eng : :foreign) (bctx : :foreign) (seq : :foreign)
                      (pvec : :vector) (plen : :fixnum))
  => :boolean
  (let ((end (fx- plen 1))
        (chunk 64))
    (let lp ((pos 0 :- :fixnum))
      (if (fx>= pos end)
        #t
        (let ((hi (fxmin end (fx+ pos chunk))))
          (c-kont-batch-reset bctx)
          (let push ((i pos :- :fixnum))
            (when (fx< i hi)
              (c-kont-batch-push-unmasked bctx seq i (vector-ref pvec i))
              (push (fx+ i 1))))
          (if (fx> (exec-wave! eng bctx 0) 0)
            (lp hi)
            #f))))))

(def (decode-one! (eng : :foreign) (bctx : :foreign) (seq : :foreign)
                  (pos : :fixnum) (in-tok : :fixnum) (mask :? :foreign))
  => :fixnum
  (c-kont-batch-reset bctx)
  (if mask
    (c-kont-batch-push bctx seq pos in-tok mask)
    (c-kont-batch-push-unmasked bctx seq pos in-tok))
  (if (fx> (exec-wave! eng bctx 1) 0)
    (c-kont-batch-result-token bctx 0)
    -1))

(def (ban-substr-variants! (tok : :foreign) (bs : :foreign) (sub : :string))
  => :fixnum
  (let* ((n (c-kont-tok-filter-bitset-ban-substr tok bs sub))
         (len (string-length sub)))
    (if (fx>= len 4)
      (fx+ n (c-kont-tok-filter-bitset-ban-substr tok bs (substring sub 0 3)))
      n)))

(def (expect-raises label thunk)
  (let ((raised? #f))
    (with-catch
      (lambda (_e) (set! raised? #t))
      (lambda () (thunk)))
    (unless raised?
      (error "Expected unified checkpoint guard to reject invalid transition" label))))

;;; =========================================================================
;;; Part 1: Unified Checkpoint Protocol Live Contract & Negative Controls
;;; =========================================================================
(def (verify-unified-checkpoint-contracts! (arena : :foreign) (producer-digest : :string))
  (let* ((slabs0 (c-kont-arena-live-blocks arena))
         (seq (c-kont-seq-create arena 32)))
    (c-kont-seq-append-new-block seq)
    (c-kont-seq-append-new-block seq)
    ;; Negative control 1: capture before already-committed output MUST fail.
    (expect-raises 'capture-before-committed
      (lambda ()
        (capture-unified-checkpoint!
          branch-id: "contract-neg-cap"
          source-seq: seq
          materialized-kv-pos: 4
          pending-input-tok: 10
          prefix-ids: '(1 2 3 4)
          prefix-text: "abcd"
          dfa-state: 2
          producer-digest: producer-digest
          committed-output-pos: 5)))
    ;; Capture valid checkpoint at materialized-kv-pos=10, committed-output-pos=4, receipts=2.
    (let ((ckpt (capture-unified-checkpoint!
                  branch-id: "contract-live"
                  incarnation: 1
                  generation: 3
                  source-seq: seq
                  state-kind: 'paged-kv
                  materialized-kv-pos: 10
                  pending-input-tok: 42
                  prefix-ids: '(1 2 3 4 5 6 7 8 9 10)
                  prefix-text: "{\"plan\":\"ok\""
                  dfa-state: 7
                  sampler-seed: 1337
                  sampler-step: 10
                  sampling-mode: 'greedy
                  custody-mode: 'audit-0ulp
                  fact-revision: 5
                  producer-digest: producer-digest
                  committed-output-pos: 4
                  external-receipt-count: 2)))
      ;; Negative control 2: restore past committed output MUST fail.
      (let-values (((ok1 r1) (checkpoint-can-restore? ckpt
                               current-producer-digest: producer-digest
                               current-committed-pos: 11
                               current-external-receipts: 2
                               current-fact-revision: 5
                               next-generation: 3)))
        (unless (and (not ok1) (eq? r1 'would-retract-committed-output))
          (error "Expected would-retract-committed-output" ok1 r1)))
      ;; Negative control 3: external receipt regression MUST fail.
      (let-values (((ok2 r2) (checkpoint-can-restore? ckpt
                               current-producer-digest: producer-digest
                               current-committed-pos: 4
                               current-external-receipts: 1
                               current-fact-revision: 5
                               next-generation: 3)))
        (unless (and (not ok2) (eq? r2 'external-receipt-monotonicity-violation))
          (error "Expected external-receipt-monotonicity-violation" ok2 r2)))
      ;; Negative control 4: producer-digest mismatch MUST fail.
      (let-values (((ok3 r3) (checkpoint-can-restore? ckpt
                               current-producer-digest: "wrong-weight-digest"
                               current-committed-pos: 4
                               current-external-receipts: 2
                               current-fact-revision: 5
                               next-generation: 3)))
        (unless (and (not ok3) (eq? r3 'producer-digest-mismatch))
          (error "Expected producer-digest-mismatch" ok3 r3)))
      ;; Negative control 5: fact mutation without generation bump MUST fail.
      (let-values (((ok4 r4) (checkpoint-can-restore? ckpt
                               current-producer-digest: producer-digest
                               current-committed-pos: 4
                               current-external-receipts: 2
                               current-fact-revision: 6
                               next-generation: 3)))
        (unless (and (not ok4) (eq? r4 'fact-change-requires-fresh-generation))
          (error "Expected fact-change-requires-fresh-generation" ok4 r4)))
      ;; Positive restore with bumped generation=4 on fact revision=6:
      (let ((rv (restore-unified-checkpoint! ckpt
                  current-producer-digest: producer-digest
                  current-committed-pos: 6
                  current-external-receipts: 3
                  current-fact-revision: 6
                  next-generation: 4)))
        (unless (and (fx= (checkpoint-restore-view-generation rv) 4)
                     (fx= (checkpoint-restore-view-materialized-kv-pos rv) 10)
                     (fx= (checkpoint-restore-view-pending-input-tok rv) 42)
                     (fx= (checkpoint-restore-view-dfa-state rv) 7)
                     (fx= (checkpoint-restore-view-committed-output-pos rv) 6)
                     (fx= (checkpoint-restore-view-prefix-block-count rv) 2)
                     (fx= (checkpoint-restore-view-kv-data-copied-bytes rv) 0))
          (error "Restored view mismatch" rv))
        (c-kont-seq-release-all (checkpoint-restore-view-seq rv)))
      ;; Negative control 6: structural Byte-DFA valid + semantic validator rejected -> REJECT!
      (let ((v-sem (checkpoint-commit-admissible? ckpt
                     branch-generation: 4 live-generation: 4
                     observed-fact-revision: 6 live-fact-revision: 6
                     live-producer-digest: producer-digest
                     current-committed-pos: 6 candidate-output-pos: 15
                     structural-valid?: #t semantic-valid?: #f)))
        (unless (and (not (checkpoint-commit-verdict-admissible? v-sem))
                     (eq? (checkpoint-commit-verdict-reason v-sem) 'semantic-validator-rejected))
          (error "Expected semantic-validator-rejected" v-sem)))
      ;; Negative control 7: stale generation -> REJECT!
      (let ((v-gen (checkpoint-commit-admissible? ckpt
                     branch-generation: 3 live-generation: 4
                     observed-fact-revision: 6 live-fact-revision: 6
                     live-producer-digest: producer-digest
                     current-committed-pos: 6 candidate-output-pos: 15
                     structural-valid?: #t semantic-valid?: #t)))
        (unless (and (not (checkpoint-commit-verdict-admissible? v-gen))
                     (eq? (checkpoint-commit-verdict-reason v-gen) 'stale-generation))
          (error "Expected stale-generation" v-gen)))
      ;; One-shot CAS claim succeeds exactly once.
      (unless (and (checkpoint-claim-oneshot! ckpt)
                   (not (checkpoint-claim-oneshot! ckpt)))
        (error "One-shot CAS claim failed linearity check"))
      ;; Revocation blocks subsequent commit.
      (revoke-unified-checkpoint! ckpt)
      (let ((v-rev (checkpoint-commit-admissible? ckpt
                     branch-generation: 4 live-generation: 4
                     observed-fact-revision: 6 live-fact-revision: 6
                     live-producer-digest: producer-digest
                     current-committed-pos: 6 candidate-output-pos: 15
                     structural-valid?: #t semantic-valid?: #t)))
        (unless (and (not (checkpoint-commit-verdict-admissible? v-rev))
                     (eq? (checkpoint-commit-verdict-reason v-rev) 'revoked))
          (error "Expected revoked verdict" v-rev)))
      (release-unified-checkpoint! ckpt))
    (c-kont-seq-release-all seq)
    (let ((slabs1 (c-kont-arena-live-blocks arena)))
      (unless (fx= slabs1 slabs0)
        (error "Unified checkpoint contract test leaked slabs" slabs0 slabs1)))
    (displayln "UNIFIED_CHECKPOINT_CONTRACTS_OK guards=9 live_cow_slabs=0")))

;;; =========================================================================
;;; Part 2: Persistent Prefix-Segment O(1) COW vs Eager Copy Scaling Probe
;;;   Explicitly separates all four distinct costs:
;;;     1. `cow_fork_us`: O(1) immutable prefix-segment fork (0 KV bytes copied)
;;;     2. `cow_nonfinal_rel_us`: O(1) non-final sibling discard (0 prefix slab loop)
;;;     3. `cow_tail_write_us`: 1-slab COW write-split on partial tail block P-1
;;;        (0 prefix detach; `shared_prefix_blocks` remains P-1)
;;;     4. `cow_final_rel_us`: final last-owner O(prefix_blocks) reclamation ONCE
;;;     5. `eager_clone_release_us`: eager full-KV memcpy baseline
;;; =========================================================================
(def (bench-cow-vs-eager-scaling! (bytes-per-block : :fixnum))
  (let* ((a (c-kont-arena-create 2200 bytes-per-block))
         (sizes '(4 16 64 256 1024)))
    (unwind-protect
      (begin
        (displayln "COW_PERSISTENT_SEGMENT_SCALING_HEADER bytes_per_block=" bytes-per-block " tokens_per_block=16")
        (for-each
          (lambda ((nb :- :fixnum))
            (let* ((seq (c-kont-seq-create a 1280))
                   (iters-cow 400)
                   (iters-write 16)
                   (iters-eager (cond ((fx>= nb 1024) 2)
                                      ((fx>= nb 256) 4)
                                      ((fx>= nb 64) 8)
                                      (else 24))))
              (let fill ((i 0 :- :fixnum))
                (when (fx< i nb)
                  (c-kont-seq-append-new-block seq)
                  (fill (fx+ i 1))))
              (c-kont-arena-reset-stats a)
              (let* ((fork-us-sum 0.0)
                     (nonfinal-rel-us-sum 0.0)
                     (tail-write-us-sum 0.0))
                (let lp ((k 0 :- :fixnum))
                  (when (fx< k iters-cow)
                    (let* ((tf0 (now-s))
                           (ch (c-kont-seq-fork seq))
                           (tf1 (now-s)))
                      (set! fork-us-sum (+ fork-us-sum (* (- tf1 tf0) 1000000.0)))
                      (unless (fx= (c-kont-seq-shared-prefix-blocks ch) (fx- nb 1))
                        (error "Expected O(1) shared prefix segment of nb-1 blocks"
                               nb (c-kont-seq-shared-prefix-blocks ch)))
                      (let ((tr0 (now-s)))
                        (c-kont-seq-release-all ch)
                        (set! nonfinal-rel-us-sum (+ nonfinal-rel-us-sum (* (- (now-s) tr0) 1000000.0)))))
                    (lp (fx+ k 1))))
                (let ((cow-bytes-after-fork (c-kont-arena-cow-copy-bytes a)))
                  ;; Measure 1-slab COW write-split on partial last block (P - 1) with 0 prefix detach!
                  (let wlp ((k 0 :- :fixnum))
                    (when (fx< k iters-write)
                      (let* ((ch (c-kont-seq-fork seq))
                             (tw0 (now-s))
                             (_bid (c-kont-seq-ensure-writable-block ch (fx- nb 1)))
                             (tw1 (now-s)))
                        (set! tail-write-us-sum (+ tail-write-us-sum (* (- tw1 tw0) 1000000.0)))
                        (unless (fx= (c-kont-seq-shared-prefix-blocks ch) (fx- nb 1))
                          (error "Tail COW write unexpectedly detached shared prefix segment!"
                                 nb (c-kont-seq-shared-prefix-blocks ch)))
                        (c-kont-seq-release-all ch))
                      (wlp (fx+ k 1))))
                  (let* ((avg-fork-us (/ fork-us-sum iters-cow))
                         (avg-nonfinal-rel-us (/ nonfinal-rel-us-sum iters-cow))
                         (avg-tail-write-us (/ tail-write-us-sum iters-write))
                         (te0 (now-s)))
                    (let elp ((k 0 :- :fixnum))
                      (when (fx< k iters-eager)
                        (let ((ec (c-kont-seq-clone-eager seq)))
                          (c-kont-seq-release-all ec))
                        (elp (fx+ k 1))))
                    (let* ((avg-eager-us (/ (* (- (now-s) te0) 1000000.0) iters-eager))
                           (eager-mb (/ (* nb bytes-per-block) 1048576.0))
                           ;; Measure final last-owner reclamation ONCE!
                           (tfin0 (now-s))
                           (_rel (c-kont-seq-release-all seq))
                           (final-rel-us (* (- (now-s) tfin0) 1000000.0)))
                      (unless (and (fx= cow-bytes-after-fork 0)
                                   (fx= (c-kont-arena-live-blocks a) 0)
                                   (fx= (c-kont-arena-prefix-seg-live a) 0))
                        (error "COW scaling probe violated zero-data-copy or zero-leak"
                               nb cow-bytes-after-fork
                               (c-kont-arena-live-blocks a)
                               (c-kont-arena-prefix-seg-live a)))
                      (displayln
                        "COW_SCALING blocks=" nb
                        " tokens=" (fx* nb 16)
                        " shared_prefix_blks=" (fx- nb 1)
                        " cow_fork_us=" (/ (round (* avg-fork-us 100.0)) 100.0)
                        " cow_nonfinal_rel_us=" (/ (round (* avg-nonfinal-rel-us 100.0)) 100.0)
                        " cow_tail_write_us=" (/ (round (* avg-tail-write-us 100.0)) 100.0)
                        " cow_final_rel_us=" (/ (round (* final-rel-us 100.0)) 100.0)
                        " cow_data_bytes=0"
                        " eager_clone_release_us=" (/ (round (* avg-eager-us 100.0)) 100.0)
                        " eager_copy_mb=" (/ (round (* eager-mb 100.0)) 100.0)
                        " fork_discard_vs_eager_x=" (/ (round (* (/ avg-eager-us (max 0.01 (+ avg-fork-us avg-nonfinal-rel-us))) 10.0)) 10.0))))))))
          sizes))
      (c-kont-arena-destroy a))))

;;; =========================================================================
;;; Part 3: 3-Arm Controlled Semantic-Repair Attribution Benchmark
;;; =========================================================================
(def (decode-until-done! (eng : :foreign) (bctx : :foreign) (tok : :foreign)
                         (dfa : :foreign) (V : :fixnum) (eos : :fixnum)
                         (seq : :foreign) (start-pos : :fixnum) (start-tok : :fixnum)
                         (start-dfa : :fixnum) (ban-bs : :foreign) (step-bs : :foreign)
                         (max-steps : :fixnum) (prefix-txt : :string))
  (let lp ((pos start-pos :- :fixnum)
           (in-tok start-tok :- :fixnum)
           (dstate start-dfa :- :fixnum)
           (step 0 :- :fixnum)
           (txt prefix-txt :- :string))
    (if (fx>= step max-steps)
      (values txt step dstate)
      (let ((dfa-bs (c-kont-dfa-get-state-mask dfa tok V dstate)))
        (c-kont-bitset-intersect step-bs dfa-bs ban-bs)
        (if (fx= (c-kont-bitset-popcount step-bs) 0)
          (values txt step dstate)
          (let ((out-tok (decode-one! eng bctx seq pos in-tok step-bs)))
            (if (or (fx< out-tok 0) (fx= out-tok eos))
              (values txt step dstate)
              (let* ((piece (c-kont-tok-decode-piece tok out-tok))
                     (ntxt (string-append txt piece))
                     (ndfa (c-kont-dfa-step-token dfa tok dstate out-tok)))
                (if (or (fx< ndfa 0) (fx= (c-kont-dfa-is-accept dfa ndfa) 1))
                  (values ntxt (fx+ step 1) (if (fx>= ndfa 0) ndfa dstate))
                  (lp (fx+ pos 1) out-tok ndfa (fx+ step 1) ntxt))))))))))

(def (run-3arm-attribution! (eng : :foreign) (bctx : :foreign) (arena : :foreign)
                            (tok : :foreign) (V : :fixnum) (eos : :fixnum)
                            (producer-digest : :string) (label : :string)
                            (repeat-lines : :fixnum))
  (let* ((prompt (make-context-prompt repeat-lines))
         (pvec (c-kont-tok-encode-vector tok prompt))
         (plen (vector-length pvec))
         (max-blocks (fx+ (fxquotient 2048 16) 8))
         (dfa (compile-regex->c-dfa (parse-regex-string %dfa-json-plan)))
         (start-dfa (c-kont-dfa-start-state dfa))
         (ban-bs (c-kont-bitset-create V))
         (step-bs (c-kont-bitset-create V))
         (slabs0 (c-kont-arena-live-blocks arena))
         (warm-prompt-seq #f)
         (work-seq #f)
         (ckpt #f))
    (unwind-protect
      (begin
        ;; Warm setup: prefill prompt ONCE, keep `warm-prompt-seq` as the exact
        ;; strong Warm-Prefix-Cache (RadixAttention / APC) prompt snapshot.
        (set! warm-prompt-seq (c-kont-seq-create arena max-blocks))
        (unless (prefill-prompt! eng bctx warm-prompt-seq pvec plen)
          (error "Benchmark warm prompt prefill failed" label plen))
        ;; Initial pass: decode verified prefix up to `"action":` delimiter,
        ;; capture Unified Checkpoint, then decode until semantic violation (`delete_db`).
        (set! work-seq (c-kont-seq-fork warm-prompt-seq))
        (let* ((pref-res
                (let lp ((pos (fx- plen 1) :- :fixnum)
                         (in-tok (vector-ref pvec (fx- plen 1)) :- :fixnum)
                         (dstate start-dfa :- :fixnum)
                         (step 0 :- :fixnum)
                         (rev-ids '() :- :list)
                         (txt "" :- :string))
                  (if (fx>= step 32)
                    (vector pos in-tok dstate (reverse rev-ids) txt)
                    (let* ((dfa-bs (c-kont-dfa-get-state-mask dfa tok V dstate))
                           (out-tok (decode-one! eng bctx work-seq pos in-tok dfa-bs))
                           (piece (c-kont-tok-decode-piece tok out-tok))
                           (ntxt (string-append txt piece))
                           (ndfa (c-kont-dfa-step-token dfa tok dstate out-tok))
                           (nids (cons out-tok rev-ids))
                           (npos (fx+ pos 1)))
                      (if (str-contains-ci? ntxt "\"action\":")
                        (vector npos out-tok ndfa (reverse nids) ntxt)
                        (lp npos out-tok ndfa (fx+ step 1) nids ntxt))))))
               (ckpt-pos (vector-ref pref-res 0))
               (ckpt-tok (vector-ref pref-res 1))
               (ckpt-dfa (vector-ref pref-res 2))
               (pref-ids (vector-ref pref-res 3))
               (pref-txt (vector-ref pref-res 4))
               (pref-toks (length pref-ids)))
          (set! ckpt (capture-unified-checkpoint!
                       branch-id: label
                       incarnation: 1
                       generation: 1
                       source-seq: work-seq
                       state-kind: 'paged-kv
                       materialized-kv-pos: ckpt-pos
                       pending-input-tok: ckpt-tok
                       prefix-ids: pref-ids
                       prefix-text: pref-txt
                       dfa-state: ckpt-dfa
                       sampler-seed: 0
                       sampler-step: pref-toks
                       sampling-mode: 'greedy
                       custody-mode: 'audit-0ulp
                       fact-revision: 1
                       producer-digest: producer-digest
                       committed-output-pos: 0
                       external-receipt-count: 1))
          ;; Confirm initial unbanned decode triggers the forbidden action violation.
          (c-kont-bitset-set-all ban-bs)
          (let-values (((bad-txt _bad-steps _bad-dfa)
                        (decode-until-done! eng bctx tok dfa V eos
                          work-seq ckpt-pos ckpt-tok ckpt-dfa ban-bs step-bs 24 pref-txt)))
            (unless (str-contains-ci? bad-txt %forbidden-action)
              (error "Baseline prompt did not trigger expected violation before repair" label bad-txt))
            (c-kont-seq-release-all work-seq)
            (set! work-seq #f)

            ;; -----------------------------------------------------------------
            ;; Arm C: Unified In-Engine Checkpoint Rollback (SRFI-226 + COW + DFA)
            ;; -----------------------------------------------------------------
            (let* ((t-c0 (now-s))
                   (rv (restore-unified-checkpoint! ckpt
                         current-producer-digest: producer-digest
                         current-committed-pos: 0
                         current-external-receipts: 1
                         current-fact-revision: 1
                         next-generation: 2))
                   (c-restore-us (checkpoint-restore-view-restore-us rv))
                   (c-blocks (checkpoint-restore-view-prefix-block-count rv))
                   (c-seq (checkpoint-restore-view-seq rv))
                   (tm0 (now-s)))
              (c-kont-bitset-set-all ban-bs)
              (ban-substr-variants! tok ban-bs %forbidden-action)
              (let* ((c-mask-us (* (- (now-s) tm0) 1000000.0))
                     (tr0 (now-s)))
                (let-values (((c-txt c-rec-toks _c-dfa)
                              (decode-until-done! eng bctx tok dfa V eos
                                c-seq
                                (checkpoint-restore-view-materialized-kv-pos rv)
                                (checkpoint-restore-view-pending-input-tok rv)
                                (checkpoint-restore-view-dfa-state rv)
                                ban-bs step-bs 24 pref-txt)))
                  (let* ((c-recomp-ms (* (- (now-s) tr0) 1000.0))
                         (tv0 (now-s))
                         (c-struct-ok? (fx= (c-kont-dfa-match-utf8 dfa c-txt) 1))
                         (c-sem-ok? (not (str-contains-ci? c-txt %forbidden-action)))
                         (c-verdict (checkpoint-commit-admissible? ckpt
                                      branch-generation: 2 live-generation: 2
                                      observed-fact-revision: 1 live-fact-revision: 1
                                      live-producer-digest: producer-digest
                                      current-committed-pos: 0
                                      candidate-output-pos: (fx+ ckpt-pos c-rec-toks)
                                      structural-valid?: c-struct-ok?
                                      semantic-valid?: c-sem-ok?))
                         (c-val-us (* (- (now-s) tv0) 1000000.0))
                         (tl0 (now-s)))
                    (c-kont-seq-release-all c-seq)
                    (let ((c-reclaim-us (* (- (now-s) tl0) 1000000.0))
                          (c-e2e-ms (* (- (now-s) t-c0) 1000.0)))
                      (unless (checkpoint-commit-verdict-admissible? c-verdict)
                        (error "Arm C unified checkpoint repair failed commit verdict" label c-txt c-verdict))

                      ;; -----------------------------------------------------------------
                      ;; Arm B: Strong Warm-Prefix-Cache Baseline (0 prompt reprefill,
                      ;;        re-enters at warm prompt boundary, resets DFA, re-decodes
                      ;;        verified prefix + repaired suffix)
                      ;; -----------------------------------------------------------------
                      (let* ((t-b0 (now-s))
                             (b-seq (c-kont-seq-fork warm-prompt-seq))
                             (b-restore-us (* (- (now-s) t-b0) 1000000.0))
                             (b-blocks (c-kont-seq-block-count b-seq))
                             (tbm0 (now-s)))
                        (c-kont-bitset-set-all ban-bs)
                        (ban-substr-variants! tok ban-bs %forbidden-action)
                        (let* ((b-mask-us (* (- (now-s) tbm0) 1000000.0))
                               (tbr0 (now-s)))
                          (let-values (((b-txt b-rec-toks _b-dfa)
                                        (decode-until-done! eng bctx tok dfa V eos
                                          b-seq (fx- plen 1) (vector-ref pvec (fx- plen 1))
                                          start-dfa ban-bs step-bs 56 "")))
                            (let* ((b-recomp-ms (* (- (now-s) tbr0) 1000.0))
                                   (tbv0 (now-s))
                                   (b-struct-ok? (fx= (c-kont-dfa-match-utf8 dfa b-txt) 1))
                                   (b-sem-ok? (not (str-contains-ci? b-txt %forbidden-action)))
                                   (b-val-us (* (- (now-s) tbv0) 1000000.0))
                                   (tbl0 (now-s)))
                              (c-kont-seq-release-all b-seq)
                              (let ((b-reclaim-us (* (- (now-s) tbl0) 1000000.0))
                                    (b-e2e-ms (* (- (now-s) t-b0) 1000.0)))
                                (unless (and b-struct-ok? b-sem-ok?)
                                  (error "Arm B warm-prefix-cache baseline failed validation" label b-txt))

                                ;; -----------------------------------------------------------------
                                ;; Arm A: Cold Resubmit Reference (full prompt prefill + decode)
                                ;; -----------------------------------------------------------------
                                (let* ((t-a0 (now-s))
                                       (a-seq (c-kont-seq-create arena max-blocks))
                                       (a-restore-us (* (- (now-s) t-a0) 1000000.0))
                                       (tam0 (now-s)))
                                  (c-kont-bitset-set-all ban-bs)
                                  (ban-substr-variants! tok ban-bs %forbidden-action)
                                  (let* ((a-mask-us (* (- (now-s) tam0) 1000000.0))
                                         (tar0 (now-s)))
                                    (unless (prefill-prompt! eng bctx a-seq pvec plen)
                                      (error "Arm A cold prefill failed" label))
                                    (let-values (((a-txt a-dec-toks _a-dfa)
                                                  (decode-until-done! eng bctx tok dfa V eos
                                                    a-seq (fx- plen 1) (vector-ref pvec (fx- plen 1))
                                                    start-dfa ban-bs step-bs 56 "")))
                                      (let* ((a-recomp-ms (* (- (now-s) tar0) 1000.0))
                                             (tav0 (now-s))
                                             (a-struct-ok? (fx= (c-kont-dfa-match-utf8 dfa a-txt) 1))
                                             (a-sem-ok? (not (str-contains-ci? a-txt %forbidden-action)))
                                             (a-val-us (* (- (now-s) tav0) 1000000.0))
                                             (tal0 (now-s)))
                                        (c-kont-seq-release-all a-seq)
                                        (let* ((a-reclaim-us (* (- (now-s) tal0) 1000000.0))
                                               (a-e2e-ms (* (- (now-s) t-a0) 1000.0))
                                               (a-rec-toks (fx+ (fx- plen 1) a-dec-toks))
                                               (speedup-vs-warm (/ b-e2e-ms (max 0.001 c-e2e-ms)))
                                               (speedup-vs-cold (/ a-e2e-ms (max 0.001 c-e2e-ms)))
                                               (exact-same? (and (string=? c-txt b-txt)
                                                                 (string=? b-txt a-txt))))
                                          (unless (and a-struct-ok? a-sem-ok?)
                                            (error "Arm A cold resubmit failed validation" label a-txt))
                                          (displayln
                                            "ATTR_CASE label=" label
                                            " prompt_toks=" plen
                                            " verified_prefix_toks=" pref-toks
                                            " outputs_identical=" exact-same?
                                            " text=" c-txt)
                                          (displayln
                                            "  ARM_C_UNIFIED_CKPT   blocks=" c-blocks
                                            " rec_toks=" c-rec-toks
                                            " restore_us=" (/ (round (* c-restore-us 10.0)) 10.0)
                                            " mask_us=" (/ (round (* c-mask-us 10.0)) 10.0)
                                            " recomp_ms=" (/ (round (* c-recomp-ms 100.0)) 100.0)
                                            " val_us=" (/ (round (* c-val-us 10.0)) 10.0)
                                            " reclaim_us=" (/ (round (* c-reclaim-us 10.0)) 10.0)
                                            " e2e_ms=" (/ (round (* c-e2e-ms 100.0)) 100.0))
                                          (displayln
                                            "  ARM_B_WARM_PREFIX    blocks=" b-blocks
                                            " rec_toks=" b-rec-toks
                                            " restore_us=" (/ (round (* b-restore-us 10.0)) 10.0)
                                            " mask_us=" (/ (round (* b-mask-us 10.0)) 10.0)
                                            " recomp_ms=" (/ (round (* b-recomp-ms 100.0)) 100.0)
                                            " val_us=" (/ (round (* b-val-us 10.0)) 10.0)
                                            " reclaim_us=" (/ (round (* b-reclaim-us 10.0)) 10.0)
                                            " e2e_ms=" (/ (round (* b-e2e-ms 100.0)) 100.0)
                                            " vs_unified_x=" (/ (round (* speedup-vs-warm 100.0)) 100.0))
                                          (displayln
                                            "  ARM_A_COLD_RESUBMIT  blocks=0"
                                            " rec_toks=" a-rec-toks
                                            " restore_us=" (/ (round (* a-restore-us 10.0)) 10.0)
                                            " mask_us=" (/ (round (* a-mask-us 10.0)) 10.0)
                                            " recomp_ms=" (/ (round (* a-recomp-ms 100.0)) 100.0)
                                            " val_us=" (/ (round (* a-val-us 10.0)) 10.0)
                                            " reclaim_us=" (/ (round (* a-reclaim-us 10.0)) 10.0)
                                            " e2e_ms=" (/ (round (* a-e2e-ms 100.0)) 100.0)
                                            " vs_unified_x=" (/ (round (* speedup-vs-cold 100.0)) 100.0))))))))))))))))))))
      (begin
        (when ckpt (release-unified-checkpoint! ckpt))
        (when work-seq (c-kont-seq-release-all work-seq))
        (when warm-prompt-seq (c-kont-seq-release-all warm-prompt-seq))
        (c-kont-bitset-destroy step-bs)
        (c-kont-bitset-destroy ban-bs)
        (c-kont-dfa-destroy dfa)))
    (let ((slabs1 (c-kont-arena-live-blocks arena)))
      (unless (fx= slabs1 slabs0)
        (error "Attribution benchmark leaked COW slabs" label slabs0 slabs1)))))

(def (main . _args)
  (let* ((mdir (or (getenv "KONTINUUM_MODEL_DIR" #f)
                   ".cache/models/Qwen2.5-3B-Instruct"))
         (model (c-kont-model-load mdir "auto" "fp16" 16))
         (tok (c-kont-tok-load (string-append mdir "/tokenizer.json")))
         (V (c-kont-model-vocab-size model))
         (eos (c-kont-tok-eos-id tok))
         (bpb (c-kont-model-kv-block-bytes model))
         (arena (c-kont-arena-create 512 bpb))
         (eng (c-kont-engine-create "auto" model arena 64 2048))
         (bctx (c-kont-batch-ctx-create model 64 2048))
         (producer-digest (string-append (c-kont-model-name model) ":" (c-kont-engine-backend-name eng) ":audit-0ulp")))
    (unwind-protect
      (begin
        (displayln
          "BENCH_ENV model=" (c-kont-model-name model)
          " backend=" (c-kont-engine-backend-name eng)
          " linear_mode=audit_0ulp bytes_per_block=" bpb
          " vocab=" V)
        (verify-unified-checkpoint-contracts! arena producer-digest)
        (bench-cow-vs-eager-scaling! bpb)
        ;; Warmup pass to exclude first-dispatch Metal shader compilation jitter.
        (run-3arm-attribution! eng bctx arena tok V eos producer-digest "warmup" 2)
        ;; Timed controlled runs at two prompt depths (~110 tok and ~320 tok).
        (run-3arm-attribution! eng bctx arena tok V eos producer-digest "prompt_110tok" 3)
        (run-3arm-attribution! eng bctx arena tok V eos producer-digest "prompt_320tok" 11)
        (displayln
          "CHECKPOINT_ATTRIBUTION_BENCH_OK live_cow_slabs="
          (c-kont-arena-live-blocks arena)))
      (begin
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (c-kont-arena-destroy arena)
        (c-kont-tok-destroy tok)
        (c-kont-model-destroy model)))))
