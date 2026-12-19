;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Thread Concurrency Stress & Red-Team Verification for Unified
;;; Single-Atom CAS-COW Inference Context Stores:
;;;   1. `ics-mvcc-qsbr-store`: 8-thread concurrent pin/unpin/commit/retire/reclaim
;;;      proving zero QSBR UAF (`retire-epoch < pinned-epoch` for all reclaimed slabs).
;;;   2. `ics-org-gql-store`: fail-closed incident-edge rank-mutation guard + 8-thread
;;;      concurrent upsert/add-edge/symbolic-jump verified cycle-free (`SCC = 0`) by
;;;      live `:gerbil-ascent` transitive closure.
;;;   3. `epistemic-chat-ics-bridge`: 8-thread concurrent causal turn ingestion +
;;;      concurrent `stats` readers proving zero torn reads (`atoms == 2*turns + 1`),
;;;      linear causal chain, exact byte conservation, and non-poisoning tail anchor.

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/runtime/inference-context/objects
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/causal-mvcc-ascent
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-gql-jump
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-bridge)

(export unified-atomic-ics-stores-concurrency-test)

(def (%make-valid-witness)
  (make-ics-kv-numerical-witness #t #t #t #t #t #t))

(def (%max-fx-cas! (box :~ atomic-fxbox?) (v : :fixnum))
  (let loop ()
    (let ((old (atomic-fxbox-ref box (memory-order acquire))))
      (when (fx> v old)
        (unless (fx= (atomic-fxbox-compare-and-swap! box old v (memory-order acquire-release)) old)
          (loop))))))

(def unified-atomic-ics-stores-concurrency-test
  (test-suite "Unified Single-Atom CAS-COW ICS Stores 8-Thread Concurrency Stress"

    (test-case "1. Single-Atom MVCC/QSBR: 8-Thread Pin/Commit/Retire/Reclaim Zero-UAF"
      (let* ((store          (create-ics-mvcc-qsbr-store "anchor-stratum0-concurrent"))
             (max-reclaimed  (make-atomic-fxbox 0))
             (uaf-violations (make-atomic-fxbox 0))
             (reclaimed-cnt  (make-atomic-fxbox 0))
             (readers
               (let loop ((i 0) (acc '()))
                 (if (fx>= i 4)
                   acc
                   (let ((rid (string-append "reader-" (number->string i))))
                     (loop (fx+ i 1)
                           (cons
                             (spawn
                               (lambda ()
                                 (do ((k 0 (fx+ k 1))) ((fx>= k 40))
                                   (let* ((pinned (ics-mvcc-pin-reader! store rid))
                                          (max-r  (atomic-fxbox-ref max-reclaimed (memory-order acquire))))
                                     (when (fx<= pinned max-r)
                                       (atomic-fxbox-fetch-add! uaf-violations 1 (memory-order acquire-release)))
                                     (thread-yield!)
                                     (ics-mvcc-unpin-reader! store rid)))))
                             acc))))))
             (writers
               (let loop ((i 0) (acc '()))
                 (if (fx>= i 4)
                   acc
                   (let ((aid (string-append "agent-" (number->string i))))
                     (loop (fx+ i 1)
                           (cons
                             (spawn
                               (lambda ()
                                 (do ((k 0 (fx+ k 1))) ((fx>= k 25))
                                   (let ((sid (string-append aid "-slab-" (number->string k))))
                                     (ics-qsbr-retire-slab! store sid 4096)
                                     (ics-mvcc-commit-stratum-one! store aid sid "dig")
                                     (let* ((res  (ics-qsbr-reclaim-safe-slabs! store))
                                            (free (car res)))
                                       (for-each
                                         (lambda (e)
                                           (%max-fx-cas! max-reclaimed (ics-qsbr-slab-entry-retire-epoch e))
                                           (atomic-fxbox-fetch-add! reclaimed-cnt 1 (memory-order acquire-release)))
                                         free))))))
                             acc)))))))
        (for-each thread-join! (append readers writers))
        (check (atomic-fxbox-ref uaf-violations (memory-order acquire)) => 0)
        ;; One final commit + reclaim drains every remaining retired slab cleanly
        (ics-mvcc-commit-stratum-one! store "drain" "final" "dig-final")
        (let ((final-res (ics-qsbr-reclaim-safe-slabs! store)))
          (check (length (cdr final-res)) => 0)
          (check (fx= (fx+ (atomic-fxbox-ref reclaimed-cnt (memory-order acquire))
                           (length (car final-res)))
                      100)
                 => #t))))

    (test-case "2. Single-Atom OrgGqlStore: Fail-Closed Rank Guard + 8-Thread SCC=0"
      (let ((store (create-ics-org-gql-store)))
        ;; Seed 20 nodes with ranks 1..20
        (do ((i 1 (fx+ i 1))) ((fx> i 20))
          (ics-org-gql-upsert-node!
            store
            (make-ics-org-gql-node
              (string-append "n" (number->string i))
              1 i "payload" "dig" 16 1024 '() (%make-valid-witness))))
        ;; Add edge n1 -> n2, then attempt rank inversion on n1 (1 -> 5): MUST fail closed!
        (check (ics-org-gql-add-edge! store "n1" "n2" 'DEPENDS_ON 'symbolic-gql) => #t)
        (check-exception
          (ics-org-gql-upsert-node!
            store
            (make-ics-org-gql-node "n1" 1 5 "bad-rank" "dig" 16 1024 '() (%make-valid-witness)))
          true)
        ;; 8 concurrent threads adding edges (both valid & reversed), updating metadata, and jumping
        (let ((workers
                (let loop ((w 0) (acc '()))
                  (if (fx>= w 8)
                    acc
                    (loop (fx+ w 1)
                          (cons
                            (spawn
                              (lambda ()
                                (do ((k 1 (fx+ k 1))) ((fx>= k 20))
                                  (let ((u (string-append "n" (number->string k)))
                                        (v (string-append "n" (number->string (fx+ k 1)))))
                                    (ics-org-gql-add-edge! store u v 'FOLLOWS 'concurrent-test)
                                    ;; Reverse edge MUST always be rejected
                                    (ics-org-gql-add-edge! store v u 'FOLLOWS 'concurrent-bad)
                                    ;; Same-rank metadata update is always valid
                                    (ics-org-gql-upsert-node!
                                      store
                                      (make-ics-org-gql-node u 1 k "updated" "dig2" 16 1024 '() (%make-valid-witness)))
                                    (ics-org-gql-symbolic-jump store (list u) '(FOLLOWS DEPENDS_ON) 2)))))
                            acc))))))
          (for-each thread-join! workers))
        ;; Verify global SCC=0 via live `:gerbil-ascent` transitive closure
        (let* ((edge-pairs (map (lambda (e)
                                  (cons (ics-org-gql-edge-src-id e)
                                        (ics-org-gql-edge-dst-id e)))
                                (ics-org-gql-edges store)))
               (ascent-res (ics-ascent-derive-reachable-and-cycles edge-pairs)))
          (check (fx>= (length edge-pairs) 19) => #t)
          (check (null? (cdr ascent-res)) => #t))))

    (test-case "3. Single-Atom EpistemicChatIcsBridge: 8-Thread Linear Chain & Zero Torn Stats"
      (let* ((br         (open-epistemic-chat-ics-bridge #f cut-id: "concurrent-cut" root-text: "ROOT"))
             (torn-reads (make-atomic-fxbox 0))
             (workers
               (let loop ((w 0) (acc '()))
                 (if (fx>= w 8)
                   acc
                   (loop (fx+ w 1)
                         (cons
                           (spawn
                             (lambda ()
                               (do ((k 0 (fx+ k 1))) ((fx>= k 10))
                                 (epistemic-chat-ics-ingest-turn! br "Q!" "A!")
                                 (let* ((st    (epistemic-chat-ics-stats br))
                                        (turns (cdr (assq 'turns st)))
                                        (atoms (cdr (assq 'atom-count st)))
                                        (scc0? (cdr (assq 'scc-zero? st))))
                                   (unless (and scc0? (fx= atoms (fx+ (fx* turns 2) 1)))
                                     (atomic-fxbox-fetch-add! torn-reads 1 (memory-order acquire-release)))))))
                           acc))))))
        (for-each thread-join! workers)
        (check (atomic-fxbox-ref torn-reads (memory-order acquire)) => 0)
        (let* ((st   (epistemic-chat-ics-stats br))
               (snap (epistemic-chat-ics-snapshot br)))
          (check (cdr (assq 'turns st)) => 80)
          (check (cdr (assq 'tail-id st)) => "turn-a-80")
          (check (cdr (assq 'atom-count st)) => 161)
          (check (cdr (assq 'scc-zero? st)) => #t)
          (check (cdr (assq 'extra-llm-calls st)) => 0)
          ;; Exact lossless byte conservation: 4 ("ROOT") + 80 * (2 + 2) = 324 bytes
          (check (cdr (assq 'durable-bytes st)) => 324)
          (check (and (org-snapshot-find-atom snap "turn-a-80") #t) => #t))))))
