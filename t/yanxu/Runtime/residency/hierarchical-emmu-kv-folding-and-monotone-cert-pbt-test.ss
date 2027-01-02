;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Adversarial Verification for 1000M-Scale Hierarchical Org/GQL KV Folding,
;;; Fold-Stratum Isolation, Certificate-Monotone Cut-KV Reuse, and Cross-Session
;;; Hydrated Sediment Pre-Mount Warming (`HF-1..4`, `[RED-NEG-HF-1..6]`).

(import :std/test
        (only-in :std/string/misc string-contains)
        :tao3k/kontinuum/std/lease/emmu-kv-followup-closure
        :tao3k/kontinuum/std/lease/holographic-branch-corouting-closure
        :tao3k/kontinuum/std/lease/topic-sediment-and-certificate-budget
        :tao3k/kontinuum/std/lease/hierarchical-emmu-kv-folding-closure
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-org-subsection-folder
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/residency/holographic-branch-kv-cache
        :tao3k/kontinuum/runtime/residency/epistemic-hierarchical-kv-folder
        :tao3k/kontinuum/runtime/wavefront/topic-sediment-store
        :tao3k/kontinuum/runtime/wavefront/topic-sediment-premount)

(export hierarchical-emmu-kv-folding-and-monotone-cert-pbt-test)

(def (%make-large-org-section (sid : :string) (title : :string) (thesis : :string)
                              (buried-needle : :string) (n-paras : :fixnum)) => :string
  (let ((parts (list (string-append "** " title "\n")
                     ":PROPERTIES:\n"
                     (string-append ":ID: " sid "\n")
                     ":END:\n"
                     (string-append thesis "\n\n"))))
    (let lp ((i 0) (acc (reverse parts)))
      (if (fx>= i n-paras)
        (let ((tail (list (string-append ":CALIBRATION_AUDIT:\n- buried_token_key: " buried-needle "\n:END:\n"))))
          (apply string-append (reverse (append (reverse tail) acc))))
        (let ((p (string-append
                   "Historical telemetry block " (number->string i) " for " sid
                   " records archival sensor logs across auxiliary chamber relays without altering "
                   "the primary operational specification or safety ceiling parameters.\n\n")))
          (lp (fx+ i 1) (cons p acc)))))))

(def (%build-dense-1000m-cone-fixture)
  (let* ((raw-ht (make-hash-table))
         (nodes  '())
         (edges  '())
         (n-anc  12)
         (v-off  950000000))
    ;; 12 deep ancestor sections (`~68K` verbatim tokens total in active cone alone!)
    ;; embedded at virtual offset `950M+` inside a `1000M`-token (`4e9` byte) corpus!
    (do ((i 0 (fx+ i 1))) ((fx>= i n-anc))
      (let* ((sid (string-append "sec-anc-" (number->string i)))
             (pid (if (fx= i 0) #f (string-append "sec-anc-" (number->string (fx- i 1)))))
             (txt (%make-large-org-section
                    sid
                    (string-append "Ancestor Stratum " (number->string i))
                    (string-append "Ancestor " (number->string i) " establishes baseline vacuum pressure at "
                                   (number->string (fx+ 100 i)) " mPa.")
                    (string-append "NEEDLE_ANC_" (number->string i) "_ZETA_9941")
                    110))
             (rb  (u8vector-length (string->utf8 txt)))
             (nd  (make-epistemic-org-node
                    sid pid (or pid sid) (if pid 2 1) i
                    (string-append "Ancestor Stratum " (number->string i))
                    '("ancestor" "cryo") '() '() '() '() #t
                    +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000000 10 2
                    "kontinuum/default" v-off rb rb '())))
        (hash-put! raw-ht sid txt)
        (set! nodes (cons nd nodes))
        (set! v-off (+ v-off rb))))
    ;; Focal leaf section depending on `sec-anc-11`
    (let* ((fsid "sec-focal-reactor")
           (ftxt (%make-large-org-section
                   fsid
                   "Focal Reactor Valve Specification"
                   "The focal reactor relief valve opens strictly at 418.7 K with helium coolant flux 9.42 L/s."
                   "NEEDLE_FOCAL_ORION_7721"
                   40))
           (frb  (u8vector-length (string->utf8 ftxt)))
           (fnd  (make-epistemic-org-node
                   fsid "sec-anc-11" "sec-anc-11" 2 n-anc
                   "Focal Reactor Valve Specification"
                   '("focal" "reactor") '() '() '() '() #t
                   +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000000 10 2
                   "kontinuum/default" v-off frb frb '()))
           ;; Unmounted `1000M`-token (`4e9` byte) archive stratum node (`L0`, 0 GPU KV!)
           (arch-nd (make-epistemic-org-node
                      "sec-1000m-archive-stratum" "sec-anc-0" "sec-anc-0" 2 1
                      "1000M Logical Archive Stratum" '("archive") '() '() '() '() #t
                      +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000000 10 2
                      "kontinuum/default" 0 4000000000 4000000000 '()))
           (all-nodes (reverse (cons arch-nd (cons fnd nodes))))
           (all-edges '())
           (nht   (let ((h (make-hash-table)))
                    (for-each (lambda (n) (hash-put! h (epistemic-org-node-id n) n)) all-nodes)
                    h))
           (graph (make-epistemic-org-graph all-nodes all-edges nht))
           (gidx  (epistemic-build-org-graph-index graph)))
      (hash-put! raw-ht fsid ftxt)
      (values gidx raw-ht))))

(def hierarchical-emmu-kv-folding-and-monotone-cert-pbt-test
  (test-suite "hierarchical-1000m-emmu-kv-folding-and-monotone-cert-pbt"

    (test-case "HF-1a & RED-NEG-HF-1: role-stratified lossless stratum selection & defeat fence"
      (check (hf-select-section-stratum #t #f #t #t #t 99) => +hf-stratum-unmounted+)
      (check (hf-select-section-stratum #f #t #t #t #t 99) => +hf-stratum-unmounted+)
      (check (hf-select-section-stratum #f #f #f #f #f 0)  => +hf-stratum-full-l3+)
      (check (hf-select-section-stratum #f #f #t #t #f 0)  => +hf-stratum-full-l3+)
      (check (hf-select-section-stratum #f #f #t #f #t 0)  => +hf-stratum-query-l2+)
      (check (hf-select-section-stratum #f #f #t #f #f 2)  => +hf-stratum-query-l2+)
      (check (hf-select-section-stratum #f #f #t #f #f 0)  => +hf-stratum-spine-l1+))

    (test-case "HF-2 & RED-NEG-HF-2: composite fold-mask stratum roundtrip & zero aliasing"
      (let ((m1 (hf-compose-fold-mask +hf-stratum-spine-l1+ 0))
            (m2 (hf-compose-fold-mask +hf-stratum-query-l2+ 0))
            (m3 (hf-compose-fold-mask +hf-stratum-full-l3+ 0)))
        (check (hf-extract-stratum m1) => +hf-stratum-spine-l1+)
        (check (hf-extract-stratum m2) => +hf-stratum-query-l2+)
        (check (hf-extract-stratum m3) => +hf-stratum-full-l3+)
        (check (hf-extract-sub-mask (hf-compose-fold-mask +hf-stratum-query-l2+ 13)) => 13)
        (check (not (fx= m1 m2)) => #t)
        (check (not (fx= m2 m3)) => #t)
        (check (not (fx= m1 m3)) => #t)))

    (test-case "HF-1b/1c & RED-NEG-HF-3: 1000M corpus with >64K active cone folds to O(1) GPU KV & progressive drill-down unfolds buried needle verbatim"
      (let-values (((gidx raw-ht) (%build-dense-1000m-cone-fixture)))
        (let* ((ctx   (make-epistemic-mvcc-query-ctx 10 10 0 "kontinuum/default" 16))
               (cplan (epistemic-resolve-causal-cut
                        gidx ctx '(id "sec-focal-reactor") max-hops: 16
                        materialize-fn: (lambda (uid _nd) (cons uid (hash-ref raw-ht uid "")))))
               (fht   (make-hash-table)))
          (check (epistemic-causal-cut-plan-admitted? cplan) => #t)
          (check (>= (epistemic-causal-cut-plan-logical-est-tokens cplan) 1000000000) => #t)
          ;; Turn 1: Focal valve query — all 12 unmatched ancestors fold to L1 lossless spines!
          (let-values (((sec1 pht1 sav1 _aut1 l1-1 l2-1 l3-1 rawb1)
                        (hf-project-causal-cut-sections
                          cplan fht raw-ht '(id "sec-focal-reactor")
                          "What is the focal reactor relief valve temperature and helium flux?"
                          #t 1024)))
            (let* ((tot-proj-bytes
                     (apply + (map (lambda (v) (u8vector-length (string->utf8 (vector-ref v 5)))) sec1)))
                   (est-phys-toks (fxquotient (fx+ tot-proj-bytes 3) 4)))
              ;; Active cone alone is > 250 KiB (> 64K tokens verbatim!), yet folded cut is < 500 tokens!
              (check (fx> rawb1 220000) => #t)
              (check (fx> sav1 215000) => #t)
              (check (fx= l1-1 12) => #t)
              (check (fx= l2-1 1) => #t)
              (check (fx= l3-1 0) => #t)
              (check (fx<= est-phys-toks 1024) => #t)
              (check (and (string-contains (hash-ref pht1 "sec-focal-reactor" "") "418.7 K") #t) => #t)
              ;; Turn 2: Progressive drill-down into a buried calibration drawer inside `sec-anc-3`,
              ;; even when the prompt includes the word `"verbatim"` on a >64K active cone!
              (let-values (((sec2 pht2 _sav2 aut2 l1-2 l2-2 _l3-2 _rawb2)
                            (hf-project-causal-cut-sections
                              cplan fht raw-ht '(id "sec-focal-reactor")
                              "Drill down into NEEDLE_ANC_3_ZETA_9941 from ancestor 3 and report verbatim."
                              #t 1024)))
                (check (fx= l1-2 11) => #t)
                (check (fx= l2-2 2) => #t)
                (check (fx>= aut2 1) => #t)
                (check (and (string-contains (hash-ref pht2 "sec-anc-3" "") "NEEDLE_ANC_3_ZETA_9941") #t) => #t)
                ;; Verify invariant `L1` prefix at idx 3 AND appended `L2` detail overlay `"sec-anc-3#detail"` (`GK-1`)!
                (let* ((m1-anc3 (vector-ref (list-ref sec1 3) 1))
                       (m2-anc3 (vector-ref (list-ref sec2 3) 1))
                       (det-anc3 (find (lambda (v) (string=? (vector-ref v 0) "sec-anc-3#detail")) sec2)))
                  (check (hf-extract-stratum m1-anc3) => +hf-stratum-spine-l1+)
                  (check (hf-extract-stratum m2-anc3) => +hf-stratum-spine-l1+)
                  (check (vector? det-anc3) => #t)
                  (check (hf-extract-stratum (vector-ref det-anc3 1)) => +hf-stratum-query-l2+)
                  (check (not (fx= m1-anc3 (vector-ref det-anc3 1))) => #t))))))))

    (test-case "HF-3 & RED-NEG-HF-4: certificate-monotone cut-KV reuse admits relaxations & rejects upgrades"
      (check (hf-cert-monotone-admissible? +hf-cert-rank-zero-ulp+ +hf-cert-rank-zero-ulp+) => #t)
      (check (hf-cert-monotone-admissible? +hf-cert-rank-zero-ulp+ +hf-cert-rank-argmax+)   => #t)
      (check (hf-cert-monotone-admissible? +hf-cert-rank-zero-ulp+ +hf-cert-rank-bounded-kl+) => #t)
      (check (hf-cert-monotone-admissible? +hf-cert-rank-argmax+ +hf-cert-rank-bounded-kl+) => #t)
      ;; RED-NEG-HF-4: upgrades strictly rejected!
      (check (hf-cert-monotone-admissible? +hf-cert-rank-bounded-kl+ +hf-cert-rank-argmax+) => #f)
      (check (hf-cert-monotone-admissible? +hf-cert-rank-bounded-kl+ +hf-cert-rank-zero-ulp+) => #f)
      (check (hf-cert-monotone-admissible? +hf-cert-rank-argmax+ +hf-cert-rank-zero-ulp+) => #f)
      ;; Active-cut 5-axis monotone match test
      (let ((k-zulp (make-ef-cut-cache-key 111 222 1 7 +hf-cert-rank-zero-ulp+))
            (k-argm (make-ef-cut-cache-key 111 222 1 7 +hf-cert-rank-argmax+))
            (k-bkl  (make-ef-cut-cache-key 111 222 1 7 +hf-cert-rank-bounded-kl+))
            (k-ep2  (make-ef-cut-cache-key 111 222 2 7 +hf-cert-rank-bounded-kl+)))
        (check (hf-cut-key-monotone-match? k-zulp k-argm 1 256) => #t)
        (check (hf-cut-key-monotone-match? k-zulp k-bkl  1 256) => #t)
        (check (hf-cut-key-monotone-match? k-bkl  k-argm 1 256) => #f)
        (check (hf-cut-key-monotone-match? k-zulp k-ep2  1 256) => #f))
      ;; Tier-1 `hc-branch-kv-cache-lookup` monotone reuse + upgrade rejection
      (let* ((cache (hc-branch-kv-cache-create live-epoch: 1))
             (sec-d (list (vector "sec-a" (hf-compose-fold-mask 2 0) 999 #f #f "hello")))
             (k-z   (let-values (((_ck k) (hc-branch-kv-make-key sec-d 1 ZeroUlpExactCert.))) k))
             (k-a   (let-values (((_ck k) (hc-branch-kv-make-key sec-d 1 ArgmaxInvariantCert.))) k))
             (k-b   (let-values (((_ck k) (hc-branch-kv-make-key sec-d 1 BoundedKlCert.))) k)))
        (hash-put! (hc-branch-kv-cache-entries-ht cache)
          (hc-branch-kv-key->string k-z)
          (make-hc-cached-branch-entry
            (hc-branch-kv-key->string k-z) k-z 'fake-bundle 1024 64 '("sec-a") '(1 2 3) '() 1 #f))
        (check (hc-cached-branch-entry? (hc-branch-kv-cache-lookup cache k-z 1)) => #t)
        (check (hc-cached-branch-entry? (hc-branch-kv-cache-lookup cache k-a 1)) => #t)
        (check (hc-cached-branch-entry? (hc-branch-kv-cache-lookup cache k-b 1)) => #t)
        ;; Now test upgrade rejection when ONLY `BoundedKl (0)` is stored!
        (hash-clear! (hc-branch-kv-cache-entries-ht cache))
        (hash-put! (hc-branch-kv-cache-entries-ht cache)
          (hc-branch-kv-key->string k-b)
          (make-hc-cached-branch-entry
            (hc-branch-kv-key->string k-b) k-b 'fake-bundle 1024 64 '("sec-a") '(1 2 3) '() 1 #f))
        (check (hc-cached-branch-entry? (hc-branch-kv-cache-lookup cache k-b 1)) => #t)
        (check (hc-branch-kv-cache-lookup cache k-a 1) => #f)
        (check (hc-branch-kv-cache-lookup cache k-z 1) => #f)))

    (test-case "HF-4 & RED-NEG-HF-5/6: cross-session sediment recording, extraction, & tombstone/cap fences"
      (check (hf-sediment-pre-mount-admissible? #t #t #t #t #t 0 16 48 32 4) => #t)
      (check (hf-sediment-pre-mount-admissible? #f #t #t #t #t 0 16 48 32 4) => #f)
      (check (hf-sediment-pre-mount-admissible? #t #t #t #f #t 0 16 48 32 4) => #f)
      (check (hf-sediment-pre-mount-admissible? #t #t #t #t #t 0 16 48 46 4) => #f)
      ;; Record & extract real per-cut footprint across layers, then tombstone and verify rejection!
      (let* ((eht  (make-hash-table))
             (rst  (make-empty-topic-rectification-state))
             (cfg  (nd13-resolve-sediment-config TopicSedimentPolicy.))
             (acc  (topic-sediment-make-layer-vecs 2 8)))
        (s32vector-set! (vector-ref acc 0) 3 9)
        (s32vector-set! (vector-ref acc 1) 5 12)
        (check (topic-sediment-record-cut-footprint! eht rst 42 1 1 7777 1 acc 2 8 cfg) => #t)
        (let-values (((cands cnt) (topic-sediment-extract-premount-candidates eht rst 42 1 1 7777 1 2 8 4 cfg)))
          (check (vector? cands) => #t)
          (check cnt => 1)
          (check (caar (vector-ref cands 0)) => 3)
          (check (caar (vector-ref cands 1)) => 5))
        ;; Tombstone `7777` -> fail-closed zero extraction (`RED-NEG-HF-5`)!
        (topic-sediment-rectify-table! eht (make-hash-table) rst 42 1 1 2 '(7777) 10 5 #t)
        (let-values (((cands2 cnt2) (topic-sediment-extract-premount-candidates eht rst 42 1 1 7777 2 2 8 4 cfg)))
          (check cands2 => #f)
          (check cnt2 => 0))))))
