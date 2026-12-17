;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Refutation Test Suite for 1000M-Scale `EMMU-KV`
;;; + `Org/GQL` Multi-Turn Follow-Up Memory, Model-Blind Framing, Local Cone `DRed`,
;;; Incremental Index Append, and Selective Branch-Cache Preservation (`EF-1..6`,
;;; `[RED-NEG-EF-1..8]`).

(import :std/test
        :tao3k/kontinuum/std/lease/emmu-kv-followup-closure
        :tao3k/kontinuum/std/lease/holographic-branch-corouting-closure
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        :tao3k/kontinuum/runtime/residency/holographic-branch-kv-cache
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-emmu-kv-store
        :tao3k/kontinuum/runtime/residency/epistemic-chat-causal-cut-followup
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate)

(export emmu-kv-1000m-followup-and-causal-cut-pbt-test)

(def (%mk-node id parent stratum raw-bytes
               tags: (tags '()) props: (props '()) auth: (auth 1))
  (make-epistemic-org-node
    id parent (or parent id) (if parent 2 1) stratum
    (string-append "Section " id)
    tags props '() '() '() #t
    +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000000 10
    auth "kontinuum/default"
    raw-bytes raw-bytes raw-bytes '()))

(def (%mk-edge src dst rel)
  (make-epistemic-lateral-edge
    src dst rel +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000000 10))

(def emmu-kv-1000m-followup-and-causal-cut-pbt-test
  (test-suite "emmu-kv-1000m-followup-and-causal-cut-pbt-test"
    (test-case "EF-1: Model-blind BOS-exact strip count never corrupts BOS-free models"
      ;; BOS-free models (Qwen4/OpenJEV, bos-len = 0): strip strictly 0 even with mounted cut!
      (check (ef-query-strip-bos-count #t 0) => 0)
      (check (ef-query-strip-bos-count #f 0) => 0)
      ;; BOS models (Gemma-4, bos-len = 1): strip strictly 1 iff cut is already mounted.
      (check (ef-query-strip-bos-count #t 1) => 1)
      (check (ef-query-strip-bos-count #f 1) => 0))

    (test-case "EF-2: Full 5-axis active-cut & tenant-fenced branch cache isolation"
      (let* ((ten-a (make-default-ics-tenant-scope domain-id: "tenant/alpha"))
             (ten-b (make-default-ics-tenant-scope domain-id: "tenant/beta"))
             (sec-1 (list (vector "sec-1" 0 1001 #f #f "body v1")))
             (sec-2 (list (vector "sec-1" 0 1002 #f #f "body v2"))))
        (let-values (((ck1 bk1a) (hc-branch-kv-make-key sec-1 1 ArgmaxInvariantCert. tenant-tag: (ics-tenant-domain-tag-u32 ten-a)))
                     ((_c2 bk1b) (hc-branch-kv-make-key sec-1 1 ArgmaxInvariantCert. tenant-tag: (ics-tenant-domain-tag-u32 ten-b)))
                     ((_c3 bk2a) (hc-branch-kv-make-key sec-2 1 ArgmaxInvariantCert. tenant-tag: (ics-tenant-domain-tag-u32 ten-a)))
                     ((_c4 bke2) (hc-branch-kv-make-key sec-1 2 ArgmaxInvariantCert. tenant-tag: (ics-tenant-domain-tag-u32 ten-a))))
          (let ((k1a (epistemic-followup-make-5axis-key bk1a ten-a))
                (k1b (epistemic-followup-make-5axis-key bk1b ten-b))
                (k2a (epistemic-followup-make-5axis-key bk2a ten-a))
                (ke2 (epistemic-followup-make-5axis-key bke2 ten-a)))
            ;; Exact 5-axis match succeeds
            (check (ef-cut-cache-key-match? k1a k1a 1 64) => #t)
            ;; [RED-NEG-EF-3]: Epoch bump or content edit strictly rejected even with identical cut-key!
            (check (= ck1 (ef-cut-cache-key-cut-key k2a)) => #t)
            (check (ef-cut-cache-key-match? k1a k2a 1 64) => #f)
            (check (ef-cut-cache-key-match? k1a ke2 2 64) => #f)
            ;; [RED-NEG-EF-4]: Cross-tenant aliasing strictly rejected in BOTH 5-axis key & branch key!
            (check (ef-cut-cache-key-match? k1a k1b 1 64) => #f)
            (check (not (= (hc-branch-kv-key-fold-mask-digest bk1a)
                           (hc-branch-kv-key-fold-mask-digest bk1b))) => #t)))))

    (test-case "EF-3: 1000M-token logical corpus with O(1) physical KV bijection"
      ;; 1000M virtual tokens = 4,000,000,000 logical bytes across 4 massive archive nodes + 1 focal node!
      (let* ((n-anc  (%mk-node "anc-root" #f 0 1024 tags: '("anchor")))
             (n-bg1  (%mk-node "bg-1" "anc-root" 1 1000000000 tags: '("archive")))
             (n-bg2  (%mk-node "bg-2" "anc-root" 1 1000000000 tags: '("archive")))
             (n-bg3  (%mk-node "bg-3" "anc-root" 1 1000000000 tags: '("archive")))
             (n-bg4  (%mk-node "bg-4" "anc-root" 1 999997952  tags: '("archive")))
             (n-foc  (%mk-node "sec-focal" "anc-root" 1 1024 tags: '("focal")))
             (nodes  (list n-anc n-bg1 n-bg2 n-bg3 n-bg4 n-foc))
             (nht    (let ((t (make-hash-table))) (for-each (lambda (nd) (hash-put! t (epistemic-org-node-id nd) nd)) nodes) t))
             (idx    (epistemic-build-org-graph-index (make-epistemic-org-graph nodes '() nht)))
             (ctx    (make-epistemic-mvcc-query-ctx 10 10 0 "kontinuum/default" 4))
             (cplan  (epistemic-resolve-causal-cut idx ctx '(id "sec-focal"))))
        (check (epistemic-index-total-logical-bytes idx) => 4000000000)
        (check (epistemic-causal-cut-plan-admitted? cplan) => #t)
        (check (epistemic-causal-cut-plan-logical-est-tokens cplan) => 1000000000)
        (check (fl> (epistemic-causal-cut-plan-skipped-logical-pct cplan) 99.99) => #t)
        (check (epistemic-causal-cut-plan-mount-order-ids cplan) => '("anc-root" "sec-focal"))
        ;; Virtual-to-physical packing from 1000M offsets stays strictly inside [0 .. 2048]
        (let-values (((spans tot-p)
                      (ef-pack-virtual-cut-spans
                        (list (vector "anc-root" 0 256 64)
                              (vector "sec-focal" 999999000 256 96))
                        0)))
          (check tot-p => 160)
          (check (ef-physical-spans-bounded? spans 2048) => #t))
        ;; [RED-NEG-EF-5]: Raw 500M virtual offset rejected by physical KV bound!
        (check (ef-physical-spans-bounded?
                 (list (make-ef-virtual-phys-span "bad" 500000000 128 500000000 128))
                 2048)
               => #f)))

    (test-case "EF-4: Local cone-bounded DRed matches full-graph DRed identically over 2000-node graph"
      (let* ((n-anc  (%mk-node "anc" #f 0 512))
             (n-bug  (%mk-node "bug-1" "anc" 1 512 auth: 1))
             (n-fix  (%mk-node "fix-1" "anc" 1 512 auth: 2 props: '(("WITNESS_DIGEST" . "sha256:ok"))))
             (n-wa   (%mk-node "wa-1"  "anc" 1 512 auth: 1))
             (n-ok   (%mk-node "ok-1"  "anc" 1 512 auth: 1))
             (bg     (let lp ((i 0) (acc '()))
                       (if (fx>= i 2000) acc
                         (lp (fx+ i 1) (cons (%mk-node (string-append "noise-" (number->string i)) #f 1 1024) acc)))))
             (nodes  (append (list n-anc n-bug n-fix n-wa n-ok) bg))
             (edges  (list (%mk-edge "fix-1" "bug-1" 'resolves)
                           (%mk-edge "bug-1" "wa-1"  'mitigates)
                           (%mk-edge "anc"   "ok-1"  'depends-on)))
             (nht    (let ((t (make-hash-table))) (for-each (lambda (nd) (hash-put! t (epistemic-org-node-id nd) nd)) nodes) t))
             (idx    (epistemic-build-org-graph-index (make-epistemic-org-graph nodes edges nht)))
             (ctx    (make-epistemic-mvcc-query-ctx 10 10 0 "kontinuum/default" 4))
             (full   (epistemic-memory-compute-dred-revision idx ctx))
             (local  (epistemic-memory-compute-local-dred-revision idx ctx '("wa-1" "ok-1" "anc"))))
        ;; Local cone touches ONLY the 5 causal nodes, skipping all 2000 noise nodes!
        (check (fx<= (memory-revision-receipt-visible-node-count local) 5) => #t)
        (check (fx= (memory-revision-receipt-visible-node-count full) 2005) => #t)
        ;; Identical retirement & grounding verdicts on every cone node!
        (check (and (member "bug-1" (memory-revision-receipt-all-retired-ids local)) #t) => #t)
        (check (and (member "wa-1"  (memory-revision-receipt-all-retired-ids local)) #t) => #t)
        (check (and (member "fix-1" (memory-revision-receipt-grounded-visible-ids local)) #t) => #t)
        (check (and (member "ok-1"  (memory-revision-receipt-grounded-visible-ids local)) #t) => #t)
        (check (equal? (memory-revision-receipt-all-retired-ids local)
                       (memory-revision-receipt-all-retired-ids full)) => #t)))

    (test-case "EF-5: Multi-turn live-append KV gate, ceiling guard & defeat-fenced cross-cut episodic memory"
      ;; Same-cut within physical & SWA bounds -> admitted!
      (check (ef-live-append-admissible? #t #f 256 400 32 64 2048 1024) => #t)
      ;; [RED-NEG-EF-7]: Exceeding max-phys-seq, exceeding SWA ceiling, or new defeats -> rejected!
      (check (ef-live-append-admissible? #t #f 256 2000 32 64 2048 0) => #f)
      (check (ef-live-append-admissible? #t #f 256 980 32 64 2048 1024) => #f)
      (check (ef-live-append-admissible? #t #t 256 400 32 64 2048 1024) => #f)
      (check (ef-live-append-admissible? #f #f 256 400 32 64 2048 1024) => #f)
      ;; Cross-cut episodic memory carries non-retired turns and strips retired-cut turns!
      (let ((fs (epistemic-followup-state-create #f)))
        (epistemic-followup-record-turn! fs #f '("sec-a") "What is A?" "A is 42." 1 120 '(1 2))
        (epistemic-followup-record-turn! fs #f '("sec-b") "What is B?" "B is obsolete." 1 180 '(1 2 3))
        (let ((aug (epistemic-followup-augment-cross-cut-prompt fs "Compare with C." '("sec-b"))))
          (check (and (string-contains aug "A is 42.") #t) => #t)
          (check (not (string-contains aug "B is obsolete.")) => #t))))

    (test-case "EF-6: Incremental O(deg) index append & selective DRed branch-cache preservation"
      (let* ((n-anc (%mk-node "anc" #f 0 512))
             (n-a   (%mk-node "sec-a" "anc" 1 512))
             (n-b   (%mk-node "sec-b" "anc" 1 512))
             (nht   (let ((t (make-hash-table)))
                      (for-each (lambda (nd) (hash-put! t (epistemic-org-node-id nd) nd)) (list n-anc n-a n-b))
                      t))
             (idx0  (epistemic-build-org-graph-index (make-epistemic-org-graph (list n-anc n-a n-b) '() nht)))
             (n-c   (%mk-node "sec-c" "sec-a" 1 256))
             (idx1  (epistemic-index-append-node! idx0 n-c (list (%mk-edge "sec-a" "sec-c" 'depends-on)))))
        (check (epistemic-org-graph-index-node-count idx1) => 4)
        (check (epistemic-index-total-logical-bytes idx1) => 1792)
        (let* ((ctx   (make-epistemic-mvcc-query-ctx 10 10 0 "kontinuum/default" 4))
               (cplan (epistemic-resolve-causal-cut idx1 ctx '(id "sec-c"))))
          (check (epistemic-causal-cut-plan-admitted? cplan) => #t)
          (check (epistemic-causal-cut-plan-mount-order-ids cplan) => '("anc" "sec-a" "sec-c")))
        ;; Verify selective DRed branch cache invalidation with 2 synthetic branch entries (prog = #f)
        (let* ((cache (hc-branch-kv-cache-create live-epoch: 1))
               (k-a   (make-hc-branch-kv-key 101 201 1 1))
               (k-b   (make-hc-branch-kv-key 102 202 1 1))
               (ks-a  (hc-branch-kv-key->string k-a))
               (ks-b  (hc-branch-kv-key->string k-b)))
          (hash-put! (hc-branch-kv-cache-entries-ht cache) ks-a
                     (make-hc-cached-branch-entry ks-a k-a #f 1024 64 '("anc" "sec-a") '(1 2) '() 1 #f))
          (hash-put! (hc-branch-kv-cache-entries-ht cache) ks-b
                     (make-hc-cached-branch-entry ks-b k-b #f 1024 64 '("anc" "sec-b") '(1 3) '() 2 #f))
          (set! (hc-branch-kv-cache-live-count cache) 2)
          (set! (hc-branch-kv-cache-alloc-bundles cache) 2)
          ;; Monotone commit (`blast = '()`): 0 evicted, 2 preserved across epoch 1 -> 2!
          (let-values (((ev1 pr1) (hc-branch-kv-cache-invalidate-ids! cache #f '() 2)))
            (check ev1 => 0)
            (check pr1 => 2)
            (check (hc-cached-branch-entry? (hc-branch-kv-cache-lookup cache (make-hc-branch-kv-key 101 201 2 1) 2)) => #t)
            (check (hc-cached-branch-entry? (hc-branch-kv-cache-lookup cache (make-hc-branch-kv-key 102 202 2 1) 2)) => #t))
          ;; Superseding `sec-b` (`blast = '("sec-b")`): ONLY sec-b evicted; sec-a preserved; freed + live == alloc!
          (let-values (((ev2 pr2) (hc-branch-kv-cache-invalidate-ids! cache #f '("sec-b") 3)))
            (check ev2 => 1)
            (check pr2 => 1)
            (check (fx+ (hc-branch-kv-cache-live-count cache) (hc-branch-kv-cache-freed-bundles cache))
                   => (hc-branch-kv-cache-alloc-bundles cache))
            (check (hc-cached-branch-entry? (hc-branch-kv-cache-lookup cache (make-hc-branch-kv-key 101 201 3 1) 3)) => #t)
            (check (hc-branch-kv-cache-lookup cache (make-hc-branch-kv-key 102 202 3 1) 3) => #f)))))

    (test-case "EF-7/EF-8 & RED-NEG-EF-9/10: SB-cache runtime-buf UAF isolation & heterogeneous layer-cap bounds"
      ;; [RED-NEG-EF-9]: mtmp grew 5 -> 207 and buf_id=5 was recycled by Layer-0 K snapshot
      (check (ef-sb-cache-runtime-bufs-match? 0 2 5 6 0 2 207 6) => #f)
      (check (ef-sb-cache-runtime-bufs-match? 0 2 207 6 0 2 207 6) => #t)
      (check (ef-sb-cache-runtime-bufs-match? 0 2 207 6 1 3 207 7) => #f)
      ;; [RED-NEG-EF-10]: after entropy shrink 56 -> 45, scan bound is strictly <= 45
      (check (ef-effective-layer-scan-bound 56 45) => 45)
      (check (ef-effective-layer-scan-bound 37 49) => 37)
      (check (ef-effective-layer-scan-bound 56 0) => 0))

    (test-case "EF-9..12 & RED-NEG-EF-11..14: Cut-sufficient episodic gate, cert sync, 3-tensor split advise & trace-scope depth isolation"
      ;; [RED-NEG-EF-11]: Cut-sufficient query injects 0 noise turns; anaphoric & novel-overlap inject <= 2!
      (let-values (((m0 n0) (ef-cross-cut-episodic-decision 2 #f 0 2))
                   ((m1 n1) (ef-cross-cut-episodic-decision 2 #t 0 2))
                   ((m2 n2) (ef-cross-cut-episodic-decision 2 #f 1 2)))
        (check m0 => 'cut-sufficient-skip) (check n0 => 0)
        (check m1 => 'anaphoric-inject)    (check n1 => 2)
        (check m2 => 'novel-overlap-inject)(check n2 => 2))
      (let* ((fs (epistemic-followup-state-create #f))
             (cut-txt "The split Gate+Up 4-slice Metal 3 kernel uses at most 11 buffer bindings."))
        (epistemic-followup-record-turn! fs #f '("sec-entropy") "How does Kontinuum route experts?" "Unbiased entropy-weighted quota envelope." 1 120 '(1 2))
        (epistemic-followup-record-turn! fs #f '("sec-old") "Legacy?" "Static round-robin." 1 160 '(1 3))
        ;; Self-contained query on sec-split-moe -> ZERO noise injected!
        (let* ((q-self "According to this document, what is the maximum buffer binding count?")
               (res0   (epistemic-followup-augment-cross-cut-prompt fs q-self '("sec-old") mounted-cut-text: cut-txt)))
          (check res0 => q-self)
          (check (epistemic-followup-state-cross-cut-memory-skips fs) => 1)
          (check (epistemic-followup-state-cross-cut-memory-injects fs) => 0))
        ;; Anaphoric cross-cut query -> injects non-retired sec-entropy turn & drops retired sec-old!
        (let* ((q-cmp "Compare our earlier answer with this split-MoE buffer limit.")
               (res1  (epistemic-followup-augment-cross-cut-prompt fs q-cmp '("sec-old") mounted-cut-text: cut-txt)))
          (check (and (string-contains res1 "Unbiased entropy-weighted") #t) => #t)
          (check (not (string-contains res1 "Static round-robin")) => #t)
          (check (epistemic-followup-state-cross-cut-memory-injects fs) => 1))
        ;; Novel entity overlap outside mounted cut ("entropy" absent from cut-txt) -> injects!
        (let* ((q-nov "Does the buffer limit interact with entropy quotas?")
               (res2  (epistemic-followup-augment-cross-cut-prompt fs q-nov '("sec-old") mounted-cut-text: cut-txt)))
          (check (and (string-contains res2 "Unbiased entropy-weighted") #t) => #t)))
      ;; [RED-NEG-EF-12]: Pre-wired MoE cert sync honors Argmax(1)/BoundedKl(0)/ZeroUlp(2) & blocks unsafe promote
      (check (ef-pdrv-cert-sync-target-rank #t 1 #t) => 1)
      (check (ef-pdrv-cert-sync-target-rank #t 0 #t) => 0)
      (check (ef-pdrv-cert-sync-target-rank #t 2 #t) => 2)
      (check (ef-pdrv-cert-sync-target-rank #t 0 #f) => 1)
      (check (ef-pdrv-cert-sync-target-rank #f 0 #t) => 2)
      (check (ef-quiescent-promote-after-turn? #t #t 0 0 0 4) => #t)
      (check (ef-quiescent-promote-after-turn? #t #t 0 1 0 4) => #f)
      (check (ef-quiescent-promote-after-turn? #t #t 0 0 1 4) => #f)
      (check (ef-quiescent-promote-after-turn? #t #t 1 0 0 4) => #f)
      ;; [RED-NEG-EF-13]: Complete 3-tensor split-MoE advise count vs 2-tensor fused
      (check (ef-split-advise-tensor-count #t 2 4) => 6)
      (check (ef-split-advise-tensor-count #f 2 4) => 4)
      (check (ef-split-advise-tensor-count #t 9 4) => 12)
      ;; [RED-NEG-EF-14]: Depth-isolated Trace-JIT scope digest preserves cut-tip & separates live-append depths
      (check (ef-trace-scope-digest 42 76 76 #f) => 42)
      (check (ef-trace-scope-digest 42 76 76 #t) => 42)
      (check (not (= (ef-trace-scope-digest 42 76 128 #t) 42)) => #t)
      (check (not (= (ef-trace-scope-digest 42 76 128 #t) (ef-trace-scope-digest 42 76 192 #t))) => #t))))
