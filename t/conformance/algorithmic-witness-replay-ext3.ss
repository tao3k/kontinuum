;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Third lazy witness replay shard (Witnesses #49+) loaded on demand by
;;; `t/conformance/algorithmic-witness-replay.ss` (kept modular and < 800 LOC).

(import "./witness-replay-common"
        (only-in :clan/poo/object .@ .o .+ .call)
        :tao3k/kontinuum/std/algorithms/diamond-suffix-salvage
        :tao3k/kontinuum/std/algorithms/moe-spine-shaper
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        :tao3k/kontinuum/reasoning/lineage/long-horizon-resumable-coordinator
        :tao3k/kontinuum/std/algorithms/interval-pruner
        :tao3k/kontinuum/std/algorithms/utf-bpe-normalizer
        :tao3k/kontinuum/std/algorithms/quant-codecs
        :tao3k/kontinuum/std/lease/moe-exfold-tripath
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-zero-reprefill-prewarm-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-dyadic-tiered-uma-policy
        :tao3k/kontinuum/std/algorithms/residency-vm
        :tao3k/kontinuum/std/algorithms/csr-graph
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        :tao3k/kontinuum/std/algorithms/ngram-engram
        :tao3k/kontinuum/std/algorithms/pareto-overlap-model
        :tao3k/kontinuum/std/algorithms/spherical-cone-gumbel
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-prefix-floor-tiered-disk-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-lookahead-prefetch-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-symbiotic
        :tao3k/kontinuum/std/algorithms/sherman-morrison-rls)

;; Witness #49 (`diamond-suffix-salvage`):
;; Naive DFS visits shared root 5x and enables approx KV reuse whenever cosine >= thresh,
;; ignoring `strict-zero-ulp? = #t`. Real C4 composer visits root strictly once (`1`),
;; forces `reuse-shifted-state? = #f` under strict 0-ULP, and computes exact RoPE delta.
(def (replay-diamond-suffix-naive-dfs-and-approx-zero-ulp wit)
  (let* ((cos-m   (jint (jref wit "cosineMilli")))
         (thr-m   (jint (jref wit "cosineThreshMilli")))
         (old-len (jint (jref wit "oldSpanLen")))
         (new-len (jint (jref wit "newSpanLen")))
         (budget  (jint (jref wit "waveBudget")))
         (cos-f   (/ (exact->inexact cos-m) 1000.0))
         (thr-f   (/ (exact->inexact thr-m) 1000.0))
         (rec     (capture-hot-suffix '(10 20 30 40 50) 1 99 10 1 old-len new-len cos-f))
         (ctx     (make-diamond-wave-context
                    backend-id: "cpu"
                    wave-budget: budget
                    anchor-pos: 20
                    max-seq: 128
                    strict-zero-ulp?: #t
                    allow-approx-state?: #t
                    cosine-thresh: thr-f
                    hot-suffix: rec
                    forced-skeleton-tokens: '(40 60)
                    neural-tokens: '(70 80)))
         (res     (.call DiamondWaveComposer. .compose-wave ctx))
         (splan   (.@ res salvage-plan))
         (visits  (.@ res diamond-root-visits))
         (reuse?  (.@ res reuse-shifted-state?))
         (delta   (salvage-graft-plan-rope-delta-pos splan)))
    (if (and (fx= visits 1)
             (not reuse?)
             (fx= delta (fx- new-len old-len))
             (fx<= (.@ res wave-len) budget))
      (begin
        (displayln "[WITNESS-REJECTED] diamond-suffix-salvage enforced C4 single-root="
                   visits " strict-0ulp-reuse=" reuse? " rope-delta=" delta)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] visits=" visits " reuse=" reuse? " delta=" delta)
        (exit 0)))))

;; Witness #50 (`moe-spine-shaper`):
;; Naive wide-fork MoE drafter exceeds U<=8 distinct-expert union cap and loses to B=1;
;; real `moe-spine-shaper` strictly enforces `U <= 8` and rejects non-profitable wide unions.
(def (replay-moe-spine-naive-wide-fork-union-blowup wit)
  (let* ((t-draft (jint (jref wit "tDraft")))
         (t-dense (jint (jref wit "tDense")))
         (c-exp   (jint (jref wit "cExp")))
         (top-k   (jint (jref wit "topK")))
         (u-cap   (jint (jref wit "unionCap")))
         (u-wide  (jint (jref wit "naiveWideUnion")))
         (k-acc   (jint (jref wit "kAcc")))
         (sh      (create-moe-spine-shaper #t top-k 64 u-wide 4 2 16.0))
         (toks    (make-s32vector 16 -1))
         (pars    (make-s32vector 16 -1))
         (efn     (lambda (depth tok is-fork?)
                    (cond
                      ((= depth 0) '(0 1 2 3))
                      ((not is-fork?) (list (+ 3 depth)))
                      ((= tok 500) '(50 51 52 53))
                      (else '(0 1)))))
         (beats-cap?  (moe-spine-beats-b1? t-draft t-dense c-exp top-k u-cap k-acc))
         (beats-wide? (moe-spine-beats-b1? t-draft t-dense c-exp top-k u-wide k-acc)))
    (let-values (((n u) (moe-spine-shape-tree!
                          sh 100 '(101 102 103 104) '((0 . 500) (0 . 201)) 16 toks pars efn)))
      (if (and (fx= (moe-spine-shaper-union-budget sh) u-cap)
               (fx<= u u-cap)
               (fx> (moe-spine-shaper-union-caps-enforced sh) 0)
               beats-cap?
               (not beats-wide?))
        (begin
          (displayln "[WITNESS-REJECTED] moe-spine-shaper clamped U=" u
                     "<=cap=" u-cap " caps-enforced=" (moe-spine-shaper-union-caps-enforced sh)
                     " beats-cap=" beats-cap? " beats-wide=" beats-wide? " nodes=" n)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] u=" u " beats-cap=" beats-cap? " beats-wide=" beats-wide?)
          (exit 0))))))

;; Witness #51 (`suffix-automaton-drafter`):
;; Naive short-match / unmerged-trie drafter emits stale 2-gram continuation `88` and
;; duplicates shared prefix `30` in the speculative tree; real `suffix-automaton`
;; selects longest 4-gram match `77`, enforces `min-n-floor`, and deduplicates trie prefixes.
(def (replay-suffix-automaton-naive-short-match-and-dup-trie wit)
  (let* ((long-n   (jint (jref wit "longMatchLen")))
         (floor-n  (jint (jref wit "minNFloor")))
         (shared-t (jint (jref wit "sharedPrefixToken")))
         (long-t   (jint (jref wit "longContTok")))
         (short-t  (jint (jref wit "shortContTok")))
         (sd       (make-suffix-drafter 2 8 256))
         (out      (make-s32vector 4 -1))
         (toks     (make-s32vector 16 -1))
         (pars     (make-s32vector 16 -1)))
    (suffix-drafter-ingest-list! sd
      (list 5 6 10 20 long-t 78 99 98 10 20 short-t 89 5 6 10 20))
    (let* ((k-long  (suffix-drafter-propose-into! sd 2 out 0 0))
           (got-n   (suffix-drafter-last-match-len sd))
           (got-tok (s32vector-ref out 0))
           (k-floor (suffix-drafter-propose-into! sd 2 out 0 floor-n)))
      (suffix-drafter-reset! sd)
      (suffix-drafter-ingest-list! sd
        (list 10 20 shared-t 40 50 10 20 shared-t 40 60 10 20))
      (let* ((n-tree (suffix-drafter-propose-tree sd 20 12 2 toks pars))
             (shared-root-cnt
               (let lp ((i 1) (c 0))
                 (if (fx>= i n-tree) c
                   (lp (fx+ i 1)
                       (if (and (fx= (s32vector-ref pars i) 0)
                                (fx= (s32vector-ref toks i) shared-t))
                         (fx+ c 1) c))))))
        (if (and (fx> k-long 0)
                 (fx= got-n long-n)
                 (fx= got-tok long-t)
                 (not (fx= got-tok short-t))
                 (fx= k-floor 0)
                 (fx= shared-root-cnt 1))
          (begin
            (displayln "[WITNESS-REJECTED] suffix-automaton picked longest-match n=" got-n
                       " tok=" got-tok " rejected floor=" floor-n " deduped-shared=" shared-root-cnt)
            (exit 1))
          (begin
            (displayln "[WITNESS-UNREJECTED] got-n=" got-n " got-tok=" got-tok
                       " k-floor=" k-floor " shared-cnt=" shared-root-cnt)
            (exit 0)))))))

;; Witness #52 (`long-horizon-resumable-coordinator`):
;; Naive coordinator admits stale speculative branch commits (M8) and stale dirty-cone
;; commits (M9) while leaking milestones across crashes; real 6-plane coordinator
;; blocks M8/M9 stale probes with zero dead reads, zero lost milestones, and bounded drift.
(def (replay-long-horizon-resumable-naive-stale-branch-and-drift wit)
  (let* ((h         (jint (jref wit "horizonSteps")))
         (max-drift (jint (jref wit "maxAllowedPeakDrift")))
         (max-slots (jint (jref wit "maxResumeSlots")))
         (rt        (make-lh-resumable-runtime))
         (s         (lh-rt-run-stress-workload! rt h))
         (aget      (lambda (k) (cdr (assq k s))))
         (peak      (aget 'peak-drift))
         (dead      (aget 'dead-reads))
         (lost      (aget 'resume-lost-milestones))
         (corrupt   (aget 'resume-corrupt-recoveries))
         (slots     (aget 'resume-active-slots))
         (leaks     (aget 'branch-leaks))
         (stale-w   (aget 'world-stale-commits))
         (m8-blk    (aget 'm8-rejected-stale))
         (m9-blk    (aget 'm9-blocked-stale)))
    (if (and (fx<= peak max-drift)
             (fx<= slots max-slots)
             (fx= dead 0)
             (fx= lost 0)
             (fx= corrupt 0)
             (fx= leaks 0)
             (fx= stale-w 0)
             (fx> m8-blk 0)
             (fx> m9-blk 0))
      (begin
        (displayln "[WITNESS-REJECTED] long-horizon-resumable-coordinator blocked m8=" m8-blk
                   " m9=" m9-blk " peak-drift=" peak " lost=" lost " leaks=" leaks)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] peak=" peak " dead=" dead " lost=" lost
                   " m8=" m8-blk " m9=" m9-blk)
        (exit 0)))))

;; Witness #53 (`interval-pruner`):
;; Naive inward-rounded FP16 bounds drop sub-ULP key mass and naive 1x perturbation
;; margin skips attention verification when `logit_top - logit_second <= 2 * max_perturb`;
;; real `interval-pruner.ss` outward-rounds `[K_min, K_max]` and enforces `> 2 * max_perturb`.
(def (replay-interval-pruner-naive-inward-and-margin wit)
  (let* ((sub-milli (jint (jref wit "subUlpKeyValMilli")))
         (th-milli  (jint (jref wit "thresholdMilli")))
         (ltop      (fl/ (exact->inexact (jint (jref wit "logitTopMilli"))) 1000.0))
         (lsec      (fl/ (exact->inexact (jint (jref wit "logitSecondMilli"))) 1000.0))
         (mpert     (fl/ (exact->inexact (jint (jref wit "maxPerturbMilli"))) 1000.0))
         (dom       (jint (jref wit "weaverDomain")))
         (sub-val   (fl/ (exact->inexact sub-milli) 10000.0))
         (thresh    (fl/ (exact->inexact th-milli) 1000.0))
         (slab      (interval-pruner-create 3 8))
         (keys      (make-f32vector 8 sub-val))
         (q         (make-f32vector 8 1.0))
         (kept      (make-u32vector 3 99))
         (st        (make-u32vector 5 0)))
    (interval-pruner-build-block! slab 0 keys 1 dom 0)
    (interval-pruner-build-block! slab 1 keys 1 dom 0)
    (interval-pruner-build-block! slab 2 keys 1 dom 0)
    (let* ((kmax      (f32vector-ref (interval-pruner-slab-k-max-f32 slab) 8))
           (rc        (interval-pruner-prune! slab q 3 dom 1 1 thresh kept st))
           (pruned    (u32vector-ref st 3))
           (kept-cnt  (u32vector-ref st 2))
           (cert      (margin-safe-attention-certify ltop lsec mpert)))
      (if (and (fx= rc 1)
               (fl>= kmax sub-val)
               (fx= pruned 0)
               (fx= kept-cnt 3)
               (eq? cert 'audit-full-ulp))
        (begin
          (displayln "[WITNESS-REJECTED] interval-pruner outward-rounded kmax=" kmax
                     " >= " sub-val " kept=" kept-cnt " pruned=" pruned " cert=" cert)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] rc=" rc " kmax=" kmax " pruned=" pruned " cert=" cert)
          (exit 0))))))

;; Witness #54 (`utf-bpe-normalizer`):
;; Naive stateless byte masking admits ASCII tokens while UTF-8 continuation debt > 0,
;; and naive 1-byte emission fails maximal-munch coalescing; real `utf-bpe-normalizer.ss`
;; rejects mid-UTF-8 debt violations and coalesces `"abc"` to a single token id.
(def (replay-utf-bpe-naive-mid-utf8-and-unbounded-coalesce wit)
  (let* ((debt      (jint (jref wit "prevDebt")))
         (ascii-id  (jint (jref wit "asciiTokId")))
         (cont-id   (jint (jref wit "contTokId")))
         (coal-id   (jint (jref wit "coalescedTokId")))
         (raw-cnt   (jint (jref wit "rawTokenCount")))
         (vocab     (vector
                      (u8vector 97)             ;; 0: "a"
                      (u8vector 98)             ;; 1: "b" (ASCII, lead=0)
                      (u8vector 99)             ;; 2: "c"
                      (u8vector #xB8)           ;; 3: 1 UTF-8 cont byte
                      (u8vector 97 98 99)))     ;; 4: "abc"
         (ptbl      (build-utf8-phase-table vocab))
         (atlas     (build-flat-vocab-atlas vocab 16))
         (ascii-ok? (utf8-phase-valid-token? ptbl debt ascii-id))
         (cont-ok?  (utf8-phase-valid-token? ptbl debt cont-id)))
    (let-values (((masked n-masked) (mask-draft-probs-utf8 (vector 0.2 0.2 0.2 0.2 0.2) ptbl debt))
                 ((toks ok?)        (flat-vocab-maximal-munch-coalesce atlas (u8vector 97 98 99))))
      (if (and (not ascii-ok?)
               cont-ok?
               (fx= (vector-ref masked ascii-id) 0)
               (fx>= n-masked 4)
               ok?
               (equal? toks (list coal-id))
               (fx< (length toks) raw-cnt))
        (begin
          (displayln "[WITNESS-REJECTED] utf-bpe-normalizer rejected ASCII at debt=" debt
                     " masked=" n-masked " coalesced=" toks)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] ascii-ok=" ascii-ok? " cont-ok=" cont-ok?
                     " toks=" toks)
          (exit 0))))))

;; Witness #55 (`quant-codecs`):
;; Naive FP8 packing turns finite overflow `500.0` into NaN `0x7F` and unclamped MXFP4
;; E8M0 exponent (`raw_exp=130 -> 257/255`) emits the OCP NaN sentinel; real `quant-codecs.ss`
;; saturates FP8 finite overflows to `0x7E` (`448.0`) and clamps MXFP4 E8M0 to `<= 252`.
(def (replay-quant-codecs-naive-nan-overflow-and-e8m0 wit)
  (let* ((ov-in    (exact->inexact (jint (jref wit "fp8OverflowInput"))))
         (max-code (jint (jref wit "fp8MaxFiniteCode")))
         (nan-code (jint (jref wit "fp8NanCode")))
         (mx-e8m0  (jint (jref wit "mxfp4MaxBiasedCode")))
         (nan-sent (jint (jref wit "mxfp4NanSentinel")))
         (packed   (fp8-e4m3-pack ov-in))
         (nan-pack (fp8-e4m3-pack +nan.0))
         (deq-ov   (fp8-e4m3-dequant packed))
         (src      (make-f32vector 32 0.0))
         (pkt      (make-u8vector 17 0))
         (deq      (make-f32vector 32 0.0)))
    (f32vector-set! src 0 3.0e38)
    (let* ((rc (mxfp4-quantize-dequant-f32! src pkt deq 1))
           (e8 (u8vector-ref pkt 0)))
      (if (and (fx= packed max-code)
               (not (fx= packed nan-code))
               (fx= nan-pack nan-code)
               (flfinite? deq-ov)
               (fx= rc 1)
               (fx<= e8 mx-e8m0)
               (not (fx= e8 nan-sent))
               (flfinite? (f32vector-ref deq 0)))
        (begin
          (displayln "[WITNESS-REJECTED] quant-codecs saturated fp8=" packed
                     " (nan=" nan-pack ") and clamped mxfp4-e8m0=" e8 " < " nan-sent)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] packed=" packed " e8=" e8 " rc=" rc)
          (exit 0))))))

;; Witness #56 (`moe-exfold-tripath`):
;; Naive ExFold folds Protected Spine N tokens, overflows `max-fold-fanin`, and continues
;; folding under Audit0ULP (`tau-fold-bps == 0`); real `moe-exfold-tripath.ss` keeps
;; protected tokens cold, enforces `max_fanin_seen <= max-fold-fanin`, and folds 0 at `tau=0`.
(def (replay-moe-exfold-naive-spine-fold-and-fanin wit)
  (let* ((tau      (jint (jref wit "tauFoldBps")))
         (max-fi   (jint (jref wit "maxFoldFanin")))
         (prot-tok (jint (jref wit "protectedTok")))
         (hot-exp  (jint (jref wit "hotExpert")))
         (loss-bps (jint (jref wit "lossBps")))
         (spine    (make-protected-spine-mask (list prot-tok)))
         (tbl      (make-exfold-table
                     (list (list 0 10 hot-exp 9500 loss-bps)
                           (list 0 11 hot-exp 9500 loss-bps)
                           (list 0 12 hot-exp 9500 loss-bps))))
         (routes   (list (list 0 prot-tok 10 7000)
                         (list 0 2 10 6000)
                         (list 0 3 11 6000)
                         (list 0 4 12 6000)))
         (r-act    (make-tripath-moe-router tbl tau-fold-bps: tau max-fold-fanin: max-fi))
         (r-zero   (make-tripath-moe-router tbl tau-fold-bps: 0 max-fold-fanin: max-fi))
         (res      (.call r-act .route-prefill routes spine (list hot-exp)))
         (res0     (.call r-zero .route-prefill routes spine (list hot-exp)))
         (p-cold   (hash-get res "protected_cold_count"))
         (mx-fi    (hash-get res "max_fanin_seen"))
         (fi-blk   (hash-get res "fanin_blocks_count"))
         (z-fold   (hash-get res0 "exfold_count")))
    (if (and (fx= p-cold 1)
             (fx<= mx-fi max-fi)
             (fx> fi-blk 0)
             (fx= z-fold 0))
      (begin
        (displayln "[WITNESS-REJECTED] moe-exfold-tripath kept protected=" p-cold
                   " capped max-fanin=" mx-fi "<=" max-fi " blocks=" fi-blk " audit0ulp-folds=" z-fold)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] p-cold=" p-cold " mx-fi=" mx-fi
                   " fi-blk=" fi-blk " z-fold=" z-fold)
        (exit 0)))))

;; Witness #57 (`epistemic-zero-reprefill-prewarm`):
;; Naive direct Super32 blinding over recurrent-GDN or inside an active SWA window
;; or with weakened cert rank (< 1 for L_global <= 5) causes silent bleed.
;; Real Law 20 policy routes GDN -> `'isolated-cut-fallback`, SWA-inside ->
;; `'zero-reprefill-emmu-slab-switch`, and weak cert rank -> `'rejected`.
(def (replay-zero-reprefill-naive-gdn-and-swa-bleed wit)
  (let* ((sp-toks (jint (jref wit "spineRawToks")))
         (ea-toks (jint (jref wit "entARawToks")))
         (eb-toks (jint (jref wit "entBRawToks")))
         (swa-win (jint (jref wit "swaWindow")))
         (w-cert  (jint (jref wit "weakCertRank")))
         (g-lay   (jint (jref wit "globalLayers")))
         (lo      (zero-reprefill-plan-aligned-layout
                    ZeroReprefillFocalSwitchPolicy. "__spine__" sp-toks
                    (list (list "sec-a" ea-toks #f) (list "sec-b" eb-toks #f)) 0 #f))
         (sw-gdn  (zero-reprefill-evaluate-switch
                    ZeroReprefillFocalSwitchPolicy. lo '("sec-a") #t #t g-lay 2 #f 0 0))
         (sw-swa  (zero-reprefill-evaluate-switch
                    ZeroReprefillFocalSwitchPolicy. lo '("sec-b") #f #t g-lay 1 #t swa-win 0))
         (sw-crt  (zero-reprefill-evaluate-switch
                    ZeroReprefillFocalSwitchPolicy. lo '("sec-a") #f #t g-lay w-cert #f 0 0))
         (m-gdn   (zero-reprefill-switch-plan-dispatch-mode sw-gdn))
         (m-swa   (zero-reprefill-switch-plan-dispatch-mode sw-swa))
         (m-crt   (zero-reprefill-switch-plan-dispatch-mode sw-crt)))
    (if (and (eq? m-gdn 'isolated-cut-fallback)
             (eq? m-swa 'zero-reprefill-emmu-slab-switch)
             (eq? m-crt 'rejected))
      (begin
        (displayln "[WITNESS-REJECTED] epistemic-zero-reprefill-prewarm fenced gdn=" m-gdn
                   " swa-inside=" m-swa " weak-cert=" m-crt)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] gdn=" m-gdn " swa=" m-swa " crt=" m-crt)
        (exit 0)))))

;; Witness #58 (`residency-vm`):
;; Naive VM evictor evicts pinned backbone or stale-QSBR slots and allows SLC quota > 24 MiB.
;; Real `residency-vm` enforces inward alignment, rejects pinned & un-fenced QSBR evictions,
;; and rejects SLC partition exceeding 24 MiB / < 8 MiB UI headroom.
(def (replay-residency-vm-naive-outward-and-qsbr wit)
  (let* ((off    (jint (jref wit "offset")))
         (blen   (jint (jref wit "byteLen")))
         (ps     (jint (jref wit "pageSize")))
         (cpu-ep (jint (jref wit "cpuSafeEpoch")))
         (gpu-ep (jint (jref wit "gpuFenceEpoch")))
         (ret-ep (jint (jref wit "retireEpoch")))
         (tlb    (jint (jref wit "tlbMib")))
         (lat    (jint (jref wit "latticeMib")))
         (cor    (jint (jref wit "coreMib")))
         (slc    (jint (jref wit "chipSlcMib")))
         (lo     (residency-inward-lo off ps))
         (hi     (residency-inward-hi (fx+ off blen) ps))
         (pin-ok (residency-evict-admitted? #t 100 100 ret-ep #t))
         (qsb-ok (residency-evict-admitted? #f cpu-ep gpu-ep ret-ep #t))
         (slc-ok (slc-partition-within-quota? tlb lat cor slc)))
    (if (and (fx>= lo off)
             (fx<= hi (fx+ off blen))
             (not pin-ok)
             (not qsb-ok)
             (not slc-ok))
      (begin
        (displayln "[WITNESS-REJECTED] residency-vm enforced inward=[" lo "," hi "] rejected pinned="
                   pin-ok " stale-qsbr=" qsb-ok " slc-quota=" slc-ok)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] lo=" lo " hi=" hi " pin=" pin-ok " qsb=" qsb-ok " slc=" slc-ok)
        (exit 0)))))

;; Witness #59 (`csr-graph`):
;; Naive scheduler emits topo order on a cyclic graph and admits forward parent pointers.
;; Real `csr-graph` fails closed on cycles and rejects `parent[i] >= i` trees.
(def (replay-csr-graph-naive-cycle-and-parent wit)
  (let* ((n     (jint (jref wit "nNodes")))
         (raw-e (jref wit "cycleEdges"))
         (raw-p (jref wit "badParentVec"))
         (edges (map (lambda (e) (cons (jint (car e)) (jint (cadr e)))) raw-e))
         (pvec  (list->vector (map jint raw-p)))
         (g     (csr-build-dag n edges))
         (acyc? (csr-dag-acyclic? g))
         (topo  (csr-dag-topo-order g))
         (tree? (csr-tree-parent-array-valid? pvec)))
    (if (and (not acyc?) (not topo) (not tree?))
      (begin
        (displayln "[WITNESS-REJECTED] csr-graph rejected cyclic DAG acyc=" acyc?
                   " topo=" topo " forward-parent-tree=" tree?)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] acyc=" acyc? " topo=" topo " tree=" tree?)
        (exit 0)))))

;; Witness #60 (`vocab-bitset`):
;; Naive bitset leaves upper tail bits set (`popcount = 128 != 70`) and naive argmax picks
;; banned high-logit token or NaN. Real `vocab-bitset` masks tail bits (`popcount = 70`),
;; rejects OOB token `70`, and selects allowed finite token `67`.
(def (replay-vocab-bitset-naive-tail-and-nan wit)
  (let* ((vsz   (jint (jref wit "vocabSize")))
         (ban-t (jint (jref wit "bannedHighTok")))
         (ok-t  (jint (jref wit "allowedBestTok")))
         (nan-t (jint (jref wit "nanTok")))
         (bs    (vocab-bitset-create vsz))
         (lg    (make-f32vector (fx+ vsz 2) -5.0)))
    (vocab-bitset-set-all! bs)
    (let ((pop-all (vocab-bitset-popcount bs))
          (oob-alw (vocab-bitset-allows? bs vsz)))
      (vocab-bitset-clear-all! bs)
      (vocab-bitset-allow! bs ok-t)
      (vocab-bitset-allow! bs nan-t)
      (f32vector-set! lg ban-t 99.0)
      (f32vector-set! lg ok-t 3.5)
      (f32vector-set! lg nan-t +nan.0)
      (let ((picked (vocab-bitset-apply-and-argmax-f32 bs lg vsz)))
        (if (and (fx= pop-all vsz) (fx= oob-alw 0) (fx= picked ok-t))
          (begin
            (displayln "[WITNESS-REJECTED] vocab-bitset masked tail popcount=" pop-all
                       " oob=" oob-alw " finite-masked-argmax=" picked)
            (exit 1))
          (begin
            (displayln "[WITNESS-UNREJECTED] pop=" pop-all " oob=" oob-alw " picked=" picked)
            (exit 0)))))))

;; Witness #61 (`epistemic-dyadic-tiered-uma`):
;; Naive unchunked prefill cap (> 64) triggers cold tape recompile and naive LRU eviction
;; evicts the active focal slab. Real Law 21 policy rejects `badChunkCap = 96`, tiles
;; `195` into 4 dyadic waves (`<= 64`), and evicts `"cold-old"` while protecting `"focal-sec"`.
(def (replay-dyadic-uma-naive-unchunked-and-active-evict wit)
  (let* ((tot   (jint (jref wit "totalTokens")))
         (bcap  (jint (jref wit "badChunkCap")))
         (vcap  (jint (jref wit "validChunkCap")))
         (fid   (jref wit "focalId"))
         (nsz   (jint (jref wit "newSlabBytes")))
         (abef  (jint (jref wit "activeBytes")))
         (mcap  (jint (jref wit "maxSlabBytes")))
         (p-bad (dyadic-prefill-compute-chunks tot chunk-cap: bcap))
         (p-ok  (dyadic-prefill-compute-chunks tot chunk-cap: vcap))
         (ents  (list (list fid 2048 1) (list "cold-old" 2048 2) (list "cold-mid" 2048 5)))
         (ev    (tiered-uma-compute-lru-eviction fid nsz ents abef mcap)))
    (if (and (not (dyadic-prefill-tiling-plan-admitted? p-bad))
             (dyadic-prefill-tiling-plan-admitted? p-ok)
             (fx= (dyadic-prefill-tiling-plan-wave-count p-ok) 4)
             (uma-slab-lru-eviction-plan-admitted? ev)
             (not (uma-slab-lru-eviction-plan-active-focal-evicted? ev))
             (equal? (uma-slab-lru-eviction-plan-victim-ids ev) '("cold-old")))
      (begin
        (displayln "[WITNESS-REJECTED] epistemic-dyadic-tiered-uma rejected cap=" bcap
                   " tiled-waves=" (dyadic-prefill-tiling-plan-wave-count p-ok)
                   " lru-victims=" (uma-slab-lru-eviction-plan-victim-ids ev))
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] bad-ok=" (dyadic-prefill-tiling-plan-admitted? p-bad)
                   " foc-ev=" (uma-slab-lru-eviction-plan-active-focal-evicted? ev))
        (exit 0)))))

;; Witness #62 (`ngram-engram`):
;; Naive short-order override ignores longer order-3 context and leaves score unclamped (> 1000).
;; Real `ngram-engram` prioritizes order-3 (`101`) ahead of order-2 (`202`) and clamps score to `1000`.
(def (replay-ngram-engram-naive-unclamped-and-short wit)
  (let* ((seqA (list->s32vector (map jint (jref wit "seqA"))))
         (seqB (list->s32vector (map jint (jref wit "seqB"))))
         (qctx (list->s32vector (map jint (jref wit "queryCtx"))))
         (ovr  (jint (jref wit "overScore")))
         (tbl  (make-engram-table-raw 128 3 3)))
    (engram-insert-sequence! tbl seqA 750)
    (engram-insert-sequence! tbl seqB 800)
    (engram-insert! tbl qctx 0 3 101 ovr 0)
    (let ((res (engram-query-list tbl qctx 4)))
      (if (and (pair? res)
               (fx= (caar res) 101)
               (fx= (cdar res) 1000))
        (begin
          (displayln "[WITNESS-REJECTED] ngram-engram preserved longest-order tok="
                     (caar res) " clamped-score=" (cdar res))
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] res=" res)
          (exit 0))))))

;; Witness #63 (`pareto-overlap-model`):
;; Naive serial sum overestimates overlapped latency (`max(t_mem, t_comp)`) and unclamped
;; VSync slice (`2400 us`) violates 120Hz frame margin. Real `pareto-overlap-model` clamps
;; slice to `1500 us`, rejects `2400 us`, and bounds tree width to `6`.
(def (replay-pareto-overlap-naive-serial-and-vsync wit)
  (let* ((bytes  (jint (jref wit "bytes")))
         (flops  (jint (jref wit "flops")))
         (gbps   (jint (jref wit "peakGbps")))
         (tflops (jint (jref wit "peakTflops")))
         (req-us (jint (jref wit "reqSliceUs")))
         (infl   (jint (jref wit "inFlight")))
         (req-w  (jint (jref wit "requestedW")))
         (pbus   (jint (jref wit "perBranchUs")))
         (t-ov   (pareto-overlap-step-us bytes flops gbps tflops 1.0 0.0))
         (t-ser  (pareto-overlap-step-us bytes flops gbps tflops 0.0 0.0))
         (cl-us  (clamp-vsync-slice-us req-us))
         (adm?   (vsync-microquantum-admissible? req-us infl))
         (cl-w   (vsync-tree-width-clamp req-w pbus)))
    (if (and (fl< t-ov t-ser) (fx= cl-us 1500) (not adm?) (fx= cl-w 6))
      (begin
        (displayln "[WITNESS-REJECTED] pareto-overlap-model t-ov=" t-ov " < t-ser=" t-ser
                   " clamped-us=" cl-us " unclamped-adm=" adm? " clamped-w=" cl-w)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] t-ov=" t-ov " cl-us=" cl-us " adm=" adm? " cl-w=" cl-w)
        (exit 0)))))

;; Witness #64 (`spherical-cone-gumbel`):
;; Naive strict `UB > gamma` cone pruning drops boundary cones at `UB == gamma = 5.0`.
;; Real `spherical-cone-gumbel` retains both boundary cones `(0 1)` and bounds truncated Gumbel <= maxVal.
(def (replay-spherical-cone-naive-strict-and-gumbel wit)
  (let* ((ubs   (list->f64vector (map (lambda (x) (exact->inexact (jint x))) (jref wit "ubs"))))
         (gamma (exact->inexact (jint (jref wit "gamma"))))
         (mval  (/ (exact->inexact (jint (jref wit "maxValScaled"))) 10.0))
         (temp  (/ (exact->inexact (jint (jref wit "tempScaled"))) 10.0))
         (survs (select-surviving-cones-exact ubs gamma))
         (tr    (gumbel-sample-truncated mval temp 0.25)))
    (if (and (fx= (length survs) 2)
             (and (member 0 survs) (member 1 survs) #t)
             (fl<= tr mval))
      (begin
        (displayln "[WITNESS-REJECTED] spherical-cone-gumbel kept boundary cones=" survs
                   " truncated-gumbel=" tr " <= max=" mval)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] survs=" survs " tr=" tr)
        (exit 0)))))

;; Witness #65 (`epistemic-prefix-floor-tiered-disk`):
;; Naive ceil rounding `ceil(75/32) = 3` claims block 2 is clean (`noop`) and admits corrupt fences.
;; Real Law 22 policy computes `safe-blks = 2`, plans `'incr-range [2..3)`, and rejects corrupt/GDN-missing fences.
(def (replay-prefix-floor-naive-ceil-and-corrupt wit)
  (let* ((idx-n (jint (jref wit "indexedNkv")))
         (flr   (jint (jref wit "validPrefixFloor")))
         (pos0  (jint (jref wit "pos0")))
         (pep   (jint (jref wit "prefixEp")))
         (wep   (jint (jref wit "writeEp")))
         (cep   (jint (jref wit "compEp")))
         (ereq  (jint (jref wit "expectedRecurBufs")))
         (plan  (prefix-floor-plan-env-sync idx-n flr pos0 pep pep wep wep cep cep))
         (q-gdn (make-tier-disk-live-query "m1" 7 "fp16" "t1" 5 "e1" "sha" #t ereq))
         (f-bad (make-tier-disk-slab-fence "m1" 7 "fp16" "t1" 5 "e1" "sha" #f #f ereq))
         (f-gdn (make-tier-disk-slab-fence "m1" 7 "fp16" "t1" 5 "e1" "sha" #t #f 0)))
    (if (and (fx= (prefix-floor-env-plan-safe-blks plan) 2)
             (eq? (prefix-floor-env-plan-action plan) 'incr-range)
             (fx= (prefix-floor-env-plan-start-blk plan) 2)
             (fx= (prefix-floor-env-plan-end-blk plan) 3)
             (not (tier-disk-fence-admissible? f-bad q-gdn))
             (not (tier-disk-fence-admissible? f-gdn q-gdn)))
      (begin
        (displayln "[WITNESS-REJECTED] epistemic-prefix-floor-tiered-disk action="
                   (prefix-floor-env-plan-action plan) " safe-blks=" (prefix-floor-env-plan-safe-blks plan))
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] plan=" plan)
        (exit 0)))))

;; Witness #66 (`epistemic-causal-lookahead-prefetch`):
;; Naive streaming prefetcher allocates payload before header check (`65536 > 0`) and admits defeated prefetch.
;; Real Law 23 policy allocates `0 B` on corrupt header and rejects defeated prefetch with `speculative-gpu-bytes = 0`.
(def (replay-lookahead-naive-prealloc-and-defeated wit)
  (let* ((dlen (jint (jref wit "declaredLen")))
         (fbyt (jint (jref wit "fileBytes")))
         (mcap (jint (jref wit "maxSlabBytes")))
         (lgen (jint (jref wit "liveGen")))
         (gep  (jint (jref wit "graphEpoch")))
         (hdr  (streaming-kslab-header-admit
                 (make-stream-kslab-header-probe #t #f 1 fbyt dlen mcap)))
         (f    (make-causal-prefetch-fence-record
                 lgen "m1" 7 "fp16" "t1" gep "e-next" "sha1" #t #t 48 dlen 0))
         (q    (make-tier-disk-live-query "m1" 7 "fp16" "t1" gep "e-next" "sha1" #t 48))
         (prom (causal-lookahead-evaluate-promotion 'ready f lgen q #t)))
    (if (and (not (stream-kslab-header-decision-admit? hdr))
             (= (stream-kslab-header-decision-alloc-bytes hdr) 0)
             (eq? (causal-prefetch-promotion-plan-decision prom) 'reject-stale-or-defeated)
             (= (causal-prefetch-promotion-plan-speculative-gpu-bytes prom) 0))
      (begin
        (displayln "[WITNESS-REJECTED] epistemic-causal-lookahead-prefetch corrupt-alloc=0 promote="
                   (causal-prefetch-promotion-plan-decision prom))
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] hdr=" hdr " prom=" prom)
        (exit 0)))))

;; Witness #67 (`epistemic-gql-org-symbiotic`):
;; Naive uncalibrated LLM enrichment admits a causal back-edge cycle and a low-auth override on a high-auth node.
;; Real Law 9B calibrator rejects both (`admitted=0`, `rejected=2`) with exact constitutional reasons.
(def (replay-symbiotic-naive-cycle-and-auth wit)
  (let* ((n-auth (jint (jref wit "nodeAuthority")))
         (p-auth (jint (jref wit "proposedAuthority")))
         (act-b  (jint (jref wit "activeBranch")))
         (n1 (make-epistemic-org-node
               "n-root" #f "sub-a" 1 1 "Root" '("root") '() '() '() '() #t
               +EPISTEMIC-MODE-COMMITTED+ 0 1 1000 1 n-auth "t-s" 100 50 25 '()))
         (n2 (make-epistemic-org-node
               "n-leaf" "n-root" "sub-a" 2 1 "Leaf" '("leaf") '() '() '() '() #t
               +EPISTEMIC-MODE-COMMITTED+ 0 1 1000 1 0 "t-s" 100 50 25 '()))
         (e1 (make-epistemic-lateral-edge "n-root" "n-leaf" 'causes +EPISTEMIC-MODE-COMMITTED+ 0 1 1000 1))
         (ht (let ((h (make-hash-table))) (hash-put! h "n-root" n1) (hash-put! h "n-leaf" n2) h))
         (idx (epistemic-build-org-graph-index (make-epistemic-org-graph (list n1 n2) (list e1) ht)))
         (ctx (make-epistemic-mvcc-query-ctx 10 10 act-b "t-s" 4))
         (props (list (make-llm-enrichment-proposal 'add-lateral-edge "n-leaf" "n-root" 'causes #f p-auth "llm")
                      (make-llm-enrichment-proposal 'add-prop "n-root" #f "k" "v" p-auth "llm"))))
    (let-values (((_g _i rc) (symbiotic-machine-calibrate-enrichments props idx ctx)))
      (let ((reasons (map cdr (symbiotic-enrichment-calibration-receipt-rejected-with-reasons rc))))
        (if (and (fx= (symbiotic-enrichment-calibration-receipt-admitted-count rc) 0)
                 (fx= (symbiotic-enrichment-calibration-receipt-rejected-count rc) 2)
                 (and (memq 'scc-causal-cycle-rejected reasons) #t)
                 (and (memq 'authority-dominance-rejected reasons) #t))
          (begin
            (displayln "[WITNESS-REJECTED] epistemic-gql-org-symbiotic rejected=" reasons)
            (exit 1))
          (begin
            (displayln "[WITNESS-UNREJECTED] rc=" rc)
            (exit 0)))))))

;; Witness #68 (`sherman-morrison-rls`):
;; Naive unclamped forgetting (`0.01`) and asymmetric covariance update corrupt PD symmetry.
;; Real Sherman-Morrison RLS clamps forgetting >= 0.5, maintains exact symmetry P[0,1] == P[1,0] & PD floor.
(def (replay-sherman-morrison-naive-unclamped-and-asym wit)
  (let* ((d     (jint (jref wit "inDim")))
         (m     (jint (jref wit "outDim")))
         (bf    (/ (exact->inexact (jint (jref wit "badForgettingScaled"))) 100.0))
         (breg  (/ (exact->inexact (jint (jref wit "badRegScaled"))) 100.0))
         (xs    (list->f64vector (map (lambda (v) (/ (exact->inexact (jint v)) 10.0)) (jref wit "xScaled"))))
         (ys    (list->f64vector (map (lambda (v) (/ (exact->inexact (jint v)) 10.0)) (jref wit "yScaled"))))
         (st    (make-rls-projector d m forgetting: bf reg-lambda: breg))
         (_err  (rls-projector-update! st xs ys))
         (P     (rls-projector-state-P st)))
    (if (and (fl>= (rls-projector-state-forgetting st) 0.5)
             (fl= (f64vector-ref P 1) (f64vector-ref P 2))
             (fl>= (f64vector-ref P 0) 1.0e-6)
             (fl>= (f64vector-ref P 3) 1.0e-6)
             (fx= (rls-projector-state-updates st) 1))
      (begin
        (displayln "[WITNESS-REJECTED] sherman-morrison-rls clamped forgetting="
                   (rls-projector-state-forgetting st) " P[0,1]=" (f64vector-ref P 1))
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] forgetting=" (rls-projector-state-forgetting st))
        (exit 0)))))

(register-witness-shard-dispatch!
  (lambda (prop wit exp act)
    (cond
      ((string=? prop "naive-dfs-and-approx-kv-reuse-match-c4-diamond-zero-ulp-salvage")
       (replay-diamond-suffix-naive-dfs-and-approx-zero-ulp wit))
      ((string=? prop "naive-wide-fork-moe-drafter-beats-b1-and-respects-union-cap")
       (replay-moe-spine-naive-wide-fork-union-blowup wit))
      ((string=? prop "naive-short-match-and-unmerged-trie-match-longest-prefix-suffix-drafter")
       (replay-suffix-automaton-naive-short-match-and-dup-trie wit))
      ((string=? prop "naive-stale-branch-and-unverified-drift-match-six-plane-resumable-coordinator")
       (replay-long-horizon-resumable-naive-stale-branch-and-drift wit))
      ((string=? prop "naive-inward-fp16-rounding-and-1x-margin-gate-preserve-zero-ulp-attention")
       (replay-interval-pruner-naive-inward-and-margin wit))
      ((string=? prop "naive-stateless-byte-mask-and-greedy-split-preserve-utf8-phase-and-maximal-munch")
       (replay-utf-bpe-naive-mid-utf8-and-unbounded-coalesce wit))
      ((string=? prop "naive-fp8-overflow-nan-and-unclamped-e8m0-preserve-finite-quantization")
       (replay-quant-codecs-naive-nan-overflow-and-e8m0 wit))
      ((string=? prop "naive-unprotected-exfold-and-uncapped-fanin-preserve-spine-and-audit-zero-ulp")
       (replay-moe-exfold-naive-spine-fold-and-fanin wit))
      ((string=? prop "naive-direct-super32-blinding-over-gdn-and-inside-swa-window-is-bleed-free")
       (replay-zero-reprefill-naive-gdn-and-swa-bleed wit))
      ((string=? prop "naive-outward-eviction-and-unpinned-qsbr-skip-preserve-vm-residency-safety")
       (replay-residency-vm-naive-outward-and-qsbr wit))
      ((string=? prop "naive-unverified-topo-and-forward-parent-tree-preserve-dag-soundness")
       (replay-csr-graph-naive-cycle-and-parent wit))
      ((string=? prop "naive-unmasked-tail-word-and-nan-argmax-preserve-vocab-bitset-safety")
       (replay-vocab-bitset-naive-tail-and-nan wit))
      ((string=? prop "naive-unchunked-prefill-and-active-focal-eviction-preserve-zero-recompile-and-uma-cap")
       (replay-dyadic-uma-naive-unchunked-and-active-evict wit))
      ((string=? prop "naive-short-order-and-unclamped-score-match-longest-order-engram-prior")
       (replay-ngram-engram-naive-unclamped-and-short wit))
      ((string=? prop "naive-serial-latency-and-unclamped-vsync-slice-satisfy-roofline-and-frame-margin")
       (replay-pareto-overlap-naive-serial-and-vsync wit))
      ((string=? prop "naive-strict-gt-cone-prune-and-untruncated-gumbel-preserve-zero-ulp-argmax")
       (replay-spherical-cone-naive-strict-and-gumbel wit))
      ((string=? prop "naive-midblock-ceil-and-corrupt-disk-fence-preserve-envelope-and-zero-trust")
       (replay-prefix-floor-naive-ceil-and-corrupt wit))
      ((string=? prop "naive-corrupt-prealloc-and-defeated-prefetch-preserve-zero-alloc-and-gpu-zero")
       (replay-lookahead-naive-prealloc-and-defeated wit))
      ((string=? prop "naive-cycle-edge-and-low-authority-override-preserve-symbiotic-dag-law")
       (replay-symbiotic-naive-cycle-and-auth wit))
      ((string=? prop "naive-unclamped-forgetting-and-asymmetric-covariance-preserve-rls-pd-law")
       (replay-sherman-morrison-naive-unclamped-and-asym wit))
      (else
       (displayln "[WITNESS-UNKNOWN-PROPERTY-EXT3] " prop)
       (exit 0)))))
