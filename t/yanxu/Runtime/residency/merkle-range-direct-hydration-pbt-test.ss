;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic PBT for Constitutional Law 30:
;;;   Merkle-Authenticated `O(|M-Cone| log V)` Byte-Range `KONTGAR1` Cold Hydration
;;;   & Direct Structured Focal-Cut Closure with Deferred Lossless `orgize` SSOT
;;;   (`MK-1a..1d`, `MK-2a..2b`, `MK-3a`, `MK-4a`, `[RED-NEG-MK-1..7]`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s
                 host-storage-read-file-u8vector
                 host-storage-write-file-u8vector
                 host-storage-delete-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-process-current-pid)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-merkle-range-hydration-policy
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-elements-sexpr-search
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-sediment
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-disk-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-delta-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-merkle-index
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-merkle-store
        :tao3k/kontinuum/runtime/residency/epistemic-merkle-direct-hydration-closure)

(export merkle-range-direct-hydration-pbt-test)

(def (%mk-fact (eid : :string) (body : :string) (dom : :string) (auth : :fixnum) (kt : :fixnum))
  (make-sediment-fact-record
    (string-append "fact-" eid) eid "rel/law30-pbt" 1 auth "kontgar1/pbt"
    'complete 'valid dom 0 999999999999 kt #f #f
    (string-append "dig-" eid)
    (string-append "* ACTIVE " eid " Spec [#A]\n:PROPERTIES:\n:ID: " eid
                   "\n:EMUU_META_FACT_ID: fact-" eid
                   "\n:TENANT_DOMAIN: " dom
                   "\n:END:\n" body "\n")))

(def (%build-law30-base-manifest (n-bg : :fixnum) (dom : :string) (kt : :fixnum))
  (let* ((os  (open-output-string))
         (pad (make-string 1800 #\x)))
    (display "#+TITLE: Law 30 Base Sediment\n\n" os)
    (display (string-append "* ACTIVE Pinned Anchor [#A] :tenant_" dom ":\n") os)
    (display (string-append ":PROPERTIES:\n:ID: sec-pin-anchor\n:EMUU_STRATUM: 0\n:C4_RANK: 3\n:TENANT_DOMAIN: " dom "\n:VALID_FROM: 1\n:VALID_TO: 999999999999\n:TX_TIME: " (number->string kt) "\n:END:\n") os)
    (display "Primary reactor setpoint: 340 Volts and 14.5 mg/s.\n\n" os)
    (display (string-append "* ACTIVE Obsolete Base Node [#B] :tenant_" dom ":\n") os)
    (display (string-append ":PROPERTIES:\n:ID: sec-base-obsolete\n:EMUU_STRATUM: 1\n:C4_RANK: 2\n:TENANT_DOMAIN: " dom "\n:VALID_FROM: 1\n:VALID_TO: 999999999999\n:TX_TIME: " (number->string kt) "\n:END:\n") os)
    (display "DEPRECATED 999 Volts workaround.\n\n" os)
    (do ((i 0 (fx+ i 1))) ((fx>= i n-bg))
      (let ((id (string-append "sec-bg-" (number->string i))))
        (display (string-append "* ACTIVE Background " id " [#C] :tenant_" dom ":\n") os)
        (display (string-append ":PROPERTIES:\n:ID: " id "\n:EMUU_STRATUM: 1\n:C4_RANK: 1\n:TENANT_DOMAIN: " dom "\n:VALID_FROM: 1\n:VALID_TO: 999999999999\n:TX_TIME: " (number->string kt) "\n:END:\n") os)
        (display (string-append "Archival telemetry " (number->string i) " " pad "\n\n") os)))
    (let* ((org  (get-output-string os))
           (scn  (org-scan-projection-document org))
           (ext  (ics-extract-org-epistemic-graph-from-scanned scn "law30-pbt.org"))
           (idx  (epistemic-build-org-graph-index
                   (ics-org-sexpr-extracted-doc-epistemic-graph ext)))
           (p-ht (ics-org-sexpr-extracted-doc-raw-text-by-id ext))
           (d-ht (make-hash-table)))
      (hash-for-each (lambda (k v) (hash-put! d-ht k (ics-sediment-sha256-hex v))) p-ht)
      (let ((proj (micro-graphar-compile-index
                    idx generation-id: 1 domain-id: dom
                    payload-by-id: p-ht digest-by-id: d-ht)))
        (sediment-build-snapshot-manifest
          proj ics-sediment-sha256-hex
          root-path: "sediment/law30"
          domain-id: dom
          created-kt: kt
          rules: (list (make-sediment-rule-record
                         "rule-law30-pbt-01" "model/proposer-alpha" "verifier/endorser-beta"
                         3 3 dom 'active-persistent
                         "(proto-rule rule-law30-pbt-01 (head (derived ?x)) (body (fact ?x)))")))))))

(def (%flip-file-byte! (path : :string) (offset : :fixnum))
  (let* ((orig (host-storage-read-file-u8vector path))
         (copy (u8vector-copy orig)))
    (u8vector-set! copy offset (bitwise-xor (u8vector-ref copy offset) #x5a))
    (host-storage-write-file-u8vector path copy)
    orig))

(def (%swap-u32-offsets! (path : :string) (vid-a : :fixnum) (vid-b : :fixnum))
  (let* ((orig (host-storage-read-file-u8vector path))
         (copy (u8vector-copy orig))
         (pa   (fx+ 24 (fx* vid-a 4)))
         (pb   (fx+ 24 (fx* vid-b 4))))
    (do ((i 0 (fx+ i 1))) ((fx>= i 8))
      (let ((ta (u8vector-ref copy (fx+ pa i)))
            (tb (u8vector-ref copy (fx+ pb i))))
        (u8vector-set! copy (fx+ pa i) tb)
        (u8vector-set! copy (fx+ pb i) ta)))
    (host-storage-write-file-u8vector path copy)
    orig))

(def (%sorted-keys (ht : :t))
  (let ((ks '()))
    (hash-for-each (lambda (k _v) (set! ks (cons k ks))) ht)
    (let lp ((xs ks) (sorted '()))
      (if (null? xs) sorted
        (let ((x (car xs)))
          (lp (cdr xs)
              (let ins ((ys sorted))
                (cond ((null? ys) (list x))
                      ((string<? x (car ys)) (cons x ys))
                      (else (cons (car ys) (ins (cdr ys))))))))))))

(def merkle-range-direct-hydration-pbt-test
  (test-suite "Constitutional Law 30 — Merkle-Authenticated Range-Read & Direct Structured Cut PBT"

    (test-case "MK-1a/MK-1b Pure Domain-Separated Merkle Geometry, I/O Collapse & Policy Gate"
      (check (merkle-tree-leaf-cap 0) => 1)
      (check (merkle-tree-leaf-cap 1) => 1)
      (check (merkle-tree-leaf-cap 5) => 8)
      (check (merkle-tree-leaf-cap 6904) => 8192)
      (check (merkle-tree-depth 8192) => 13)
      ;; Domain separation: 0x00 leaf vs 0x01 internal node
      (let* ((lp (merkle-leaf-preimage-u8 3 128 64 (make-u8vector 64 7)))
             (ip (merkle-internal-preimage-u8 (make-u8vector 32 1) (make-u8vector 32 2))))
        (check (u8vector-ref lp 0) => +KONTMRK-LEAF-DOMAIN-TAG+)
        (check (u8vector-ref ip 0) => +KONTMRK-INTERNAL-DOMAIN-TAG+)
        (check (equal? lp ip) => #f))
      ;; Exact 10M & 1B archive collapse witnesses
      (check (< (* (merkle-range-io-upper-bound 4 1800 13) 2800) 25719361) => #t)
      (check (< (* (merkle-range-io-upper-bound 4 1800 20) 250000) 2571936100) => #t)
      ;; Policy fail-closed checks + slot-observation trace
      (let ((okv (merkle-range-evaluate-hydration
                   MerkleColdRangePolicy. #t #t 0 7200 1720 25719361 4 0 0 0))
            (bad-full (merkle-range-evaluate-hydration
                        MerkleColdRangePolicy. #t #t 1 7200 1720 25719361 4 0 0 0))
            (bad-rep  (merkle-range-evaluate-hydration
                        MerkleColdRangePolicy. #t #t 0 7200 1720 25719361 4 0 1 0))
            (bad-leak (merkle-range-evaluate-hydration
                        MerkleColdRangePolicy. #t #t 0 7200 1720 25719361 4 0 0 1)))
        (check (merkle-range-hydration-verdict-admitted? okv) => #t)
        (check (fl> (merkle-range-hydration-verdict-cold-io-skip-pct okv) 99.9) => #t)
        (check (pair? (merkle-range-hydration-verdict-traced-policy-slots okv)) => #t)
        (check (merkle-range-hydration-verdict-admitted? bad-full) => #f)
        (check (merkle-range-hydration-verdict-reason bad-full) => 'full-cold-file-read-violation)
        (check (merkle-range-hydration-verdict-admitted? bad-rep) => #f)
        (check (merkle-range-hydration-verdict-reason bad-rep) => 'eager-org-reparse-violation)
        (check (merkle-range-hydration-verdict-admitted? bad-leak) => #f)
        (check (merkle-range-hydration-verdict-reason bad-leak) => 'block-device-handle-leak-violation)))

    (test-case "End-to-End Multi-Chunk Seal, Range-Read, Hot Cache, Direct Cut & Deferred Org Parity + 7 Red-Team Attacks"
      (merkle-hot-projection-cache-clear!)
      (reset-mrr-merkle-store-fault-count!)
      (let* ((dom  "ops-law30-pbt")
             (kt   202612151200)
             (root (string-append "/tmp/kontinuum-law30-pbt-"
                                  (number->string (host-process-current-pid)) "-"
                                  (number->string (inexact->exact (floor (fl* (host-clock-now-s) 1000.0))))))
             (port (make-persistent-mrr-graphar-sediment-port root))
             (man  (%build-law30-base-manifest 120 dom kt))
             (pub  ((.@ port publish-snapshot!) man))
             (bcid (sediment-publish-receipt-root-cid pub)))
        (check (sediment-publish-receipt-published? pub) => #t)
        ;; Delete full manifest to guarantee 0 full-manifest reads!
        (host-storage-delete-file (string-append root "/datasets/" bcid "/snapshot.manifest.v1.sexp"))
        ;; Append Delta 1: new focal fact + cross-chunk edge + defeats `sec-base-obsolete`!
        (let* ((d1 (persistent-sediment-append-delta-chunk!
                     root dom
                     (list (%mk-fact "sec-delta-focus" "Cryo loop stabilized at 4.2 Kelvin." dom 2 (fx+ kt 10)))
                     delta-edges:
                       (list (make-micro-graphar-edge-record
                               "sec-pin-anchor" "sec-delta-focus" "e-cross-30"
                               "kontinuum/epistemic-causal-edge" 2 3 "pbt"
                               'complete 'valid 'supports dom 0 999999999999 (fx+ kt 10)))
                     newly-defeated-ids: '("sec-base-obsolete")
                     kt: (fx+ kt 10)))
               (dcid (delta-chunk-append-receipt-delta-cid d1)))
          (check (delta-chunk-append-receipt-admitted? d1) => #t)
          ;; Seal KONTMRK1 binary Merkle trees + signed anchor
          (let ((seal (persistent-sediment-seal-merkle-chain! root dom)))
            (check (merkle-chain-seal-receipt-admitted? seal) => #t)
            (check (merkle-chain-seal-receipt-chunks-sealed seal) => 2)
            (check (fx> (merkle-chain-seal-receipt-total-leaves-sealed seal) 120) => #t)

            ;; 1. Cold Boot (empty Hot cache) vs Law 18/29 baseline exact parity!
            (let* ((base-r (persistent-sediment-selective-cold-hydrate-chain
                             root dom kt (fx+ kt 20) '("sec-delta-focus" "sec-base-obsolete")))
                   (mrk1   (persistent-sediment-merkle-range-hydrate-chain
                             root dom kt (fx+ kt 20) '("sec-delta-focus" "sec-base-obsolete")))
                   ;; 2. Warm Archival Jump (Hot cache HIT + fresh Merkle verification!)
                   (mrk2   (persistent-sediment-merkle-range-hydrate-chain
                             root dom kt (fx+ kt 20) '("sec-delta-focus" "sec-base-obsolete"))))
              (check (multi-chunk-cold-hydration-receipt-admitted? base-r) => #t)
              (check (merkle-range-cold-hydration-receipt-admitted? mrk1) => #t)
              (check (merkle-range-cold-hydration-receipt-admitted? mrk2) => #t)
              ;; Zero full manifest reads, zero full cold reads, zero leaked FDs!
              (check (merkle-range-cold-hydration-receipt-full-manifest-reads mrk1) => 0)
              (check (merkle-range-cold-hydration-receipt-full-cold-file-reads mrk1) => 0)
              (check (merkle-range-cold-hydration-receipt-leaked-device-handles mrk1) => 0)
              (check (merkle-store-open-device-handle-count) => 0)
              ;; Massive cold disk I/O reduction (`> 90%` even on 120-vertex corpus!)
              (check (fl> (merkle-range-cold-hydration-receipt-cold-io-skip-pct mrk1) 90.0) => #t)
              (check (merkle-range-cold-hydration-receipt-merkle-proofs-verified mrk1) => 2)
              ;; Cold boot misses hot cache; warm jump hits hot cache (`MK-3a`)!
              (check (merkle-range-cold-hydration-receipt-hot-cache-misses mrk1) => 2)
              (check (merkle-range-cold-hydration-receipt-hot-cache-hits mrk1) => 0)
              (check (merkle-range-cold-hydration-receipt-hot-cache-hits mrk2) => 2)
              ;; RED-5 check: `sec-base-obsolete` defeated zombie is 100% absent (`0` bytes read!)
              (let ((eids1 (map car (merkle-range-cold-hydration-receipt-decoded-cold-cells mrk1)))
                    (eidsb (map car (multi-chunk-cold-hydration-receipt-decoded-cold-cells base-r))))
                (check (equal? eids1 eidsb) => #t)
                (check (and (member "sec-pin-anchor" eids1) #t) => #t)
                (check (and (member "sec-delta-focus" eids1) #t) => #t)
                (check (member "sec-base-obsolete" eids1) => #f))

              ;; 3. MK-2a & MK-2b: Direct Structured Cut vs Eager Org Round-Trip exact parity!
              (let* ((cells  (merkle-range-cold-hydration-receipt-decoded-cold-cells mrk1))
                     (metaht (merkle-range-cold-hydration-receipt-cut-meta-by-id mrk1))
                     (cedges (merkle-range-cold-hydration-receipt-cut-edges mrk1))
                     (facts  (map (lambda (kv)
                                    (let ((c (cdr kv)))
                                      (make-sediment-fact-record
                                        (micro-graphar-cold-cell-fact-id c)
                                        (micro-graphar-cold-cell-entity-id c)
                                        "rel/selective-cut" 2 2 "kontgar1/merkle-range-cold"
                                        'complete 'valid dom 0 999999999999 (fx+ kt 20) #f #f
                                        (micro-graphar-cold-cell-raw-content-digest c)
                                        (micro-graphar-cold-cell-verbatim-payload c))))
                                  cells))
                     (hrcpt  (make-sediment-hydration-receipt
                               #t 'merkle-direct-cut-hydrated 2 180 'current-truth
                               facts 120 0 0 0 0 '() '()))
                     (eager-org (ics-sediment-hydrate-to-org-ssot hrcpt "Parity Title"))
                     (scn    (org-scan-projection-document eager-org))
                     (ext    (ics-extract-org-epistemic-graph-from-scanned scn "eager://pbt"))
                     (eg-g   (ics-org-sexpr-extracted-doc-epistemic-graph ext))
                     (deferred-thunk (lambda () (ics-sediment-hydrate-to-org-ssot hrcpt "Parity Title"))))
                (let-values (((dir-g dir-raw)
                              (direct-cut-build-epistemic-org-graph
                                DirectStructuredCutPolicy. cells metaht cedges dom)))
                  ;; Exact same entity ID set in `epistemic-org-graph`!
                  (check (equal? (%sorted-keys (epistemic-org-graph-nodes-by-id dir-g))
                                 (%sorted-keys (epistemic-org-graph-nodes-by-id eg-g)))
                         => #t)
                  ;; Zero `:EMUU_META_*:` lines leaked into `raw-text-by-id`!
                  (hash-for-each
                    (lambda (_k txt)
                      (let ((n (string-length txt)) (p ":EMUU_META_") (m 11))
                        (check (let lp ((i 0))
                                 (cond ((fx> (fx+ i m) n) #f)
                                       ((string=? (substring txt i (fx+ i m)) p) #t)
                                       (else (lp (fx+ i 1)))))
                               => #f)))
                    dir-raw)
                  ;; Deferred Org SSOT thunk yields 100% bit-exact identical canonical `.org`!
                  (check (string=? (deferred-thunk) eager-org) => #t))))

            ;; 4. RED-6: Foreign tenant rejected fail-closed even with warm Hot cache!
            (let ((foreign (persistent-sediment-merkle-range-hydrate-chain
                             root "tenant-evil-attacker" kt (fx+ kt 20) '("sec-pin-anchor"))))
              (check (merkle-range-cold-hydration-receipt-admitted? foreign) => #f)
              (check (merkle-range-cold-hydration-receipt-hot-cache-hits foreign) => 0)
              (check (merkle-store-open-device-handle-count) => 0))

            ;; 5. RED-1: Flip 1 byte INSIDE selected slice `vid 0` (`sec-delta-focus`) of `verbatim_cold/chunk0.kgar` -> `merkle-proof-mismatch`!
            (let* ((dcold-path (string-append root "/delta_chunks/" dcid "/" +COLD-REL-PATH+))
                   (saved-cold (%flip-file-byte! dcold-path 56)))
              (let ((tampered (persistent-sediment-merkle-range-hydrate-chain
                                root dom kt (fx+ kt 20) '("sec-delta-focus"))))
                (check (merkle-range-cold-hydration-receipt-admitted? tampered) => #f)
                (check (merkle-range-cold-hydration-receipt-reason tampered) => 'merkle-proof-mismatch)
                (check (merkle-range-cold-hydration-receipt-decoded-cold-cells tampered) => '())
                (check (merkle-store-open-device-handle-count) => 0))
              (host-storage-write-file-u8vector dcold-path saved-cold))

            ;; 6. RED-2: Flip 1 byte inside Merkle sibling node of base `cold_merkle/chunk0.kgar` -> `merkle-proof-mismatch`!
            (let* ((bmrk-path (string-append root "/datasets/" bcid "/" +KONTMRK-REL-PATH+))
                   (saved-mrk (%flip-file-byte! bmrk-path (fx+ +KONTMRK-HEADER-BYTES+ 32))))
              (let ((bad-sib (persistent-sediment-merkle-range-hydrate-chain
                               root dom kt (fx+ kt 20) '("sec-delta-focus"))))
                (check (merkle-range-cold-hydration-receipt-admitted? bad-sib) => #f)
                (check (merkle-range-cold-hydration-receipt-reason bad-sib) => 'merkle-proof-mismatch)
                (check (merkle-store-open-device-handle-count) => 0))
              (host-storage-write-file-u8vector bmrk-path saved-mrk))

            ;; 7. RED-3: Splice/swap cold offsets of selected vertex `sec-pin-anchor` (last vid = 121) with `vid 0` -> rejected because leaf binds `(vid, lo, len)`!
            (let* ((bcold-path (string-append root "/datasets/" bcid "/" +COLD-REL-PATH+))
                   (saved-b    (%swap-u32-offsets! bcold-path 0 121)))
              (let ((spliced (persistent-sediment-merkle-range-hydrate-chain
                               root dom kt (fx+ kt 20) '("sec-pin-anchor"))))
                (check (merkle-range-cold-hydration-receipt-admitted? spliced) => #f)
                (check (merkle-store-open-device-handle-count) => 0))
              (host-storage-write-file-u8vector bcold-path saved-b))

            ;; 8. RED-4: Append `delta_2` WITHOUT re-sealing Merkle anchor -> `stale-or-foreign-merkle-anchor`!
            (let ((d2 (persistent-sediment-append-delta-chunk!
                        root dom
                        (list (%mk-fact "sec-delta-two" "New delta 2 fact." dom 2 (fx+ kt 20)))
                        kt: (fx+ kt 20))))
              (check (delta-chunk-append-receipt-admitted? d2) => #t)
              (let ((stale (persistent-sediment-merkle-range-hydrate-chain
                             root dom kt (fx+ kt 30) '("sec-delta-two"))))
                (check (merkle-range-cold-hydration-receipt-admitted? stale) => #f)
                (check (merkle-range-cold-hydration-receipt-reason stale) => 'stale-or-foreign-merkle-anchor)
                (check (merkle-store-open-device-handle-count) => 0))
              ;; Re-sealing recovers cleanly!
              (let* ((seal2 (persistent-sediment-seal-merkle-chain! root dom))
                     (ok2   (persistent-sediment-merkle-range-hydrate-chain
                              root dom kt (fx+ kt 30) '("sec-delta-two"))))
                (check (merkle-chain-seal-receipt-admitted? seal2) => #t)
                (check (merkle-range-cold-hydration-receipt-admitted? ok2) => #t)
                (check (merkle-store-open-device-handle-count) => 0)))))))))
