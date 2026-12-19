;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Official `:clan/poo/testing/property` PBT Suite (200 cases across 5
;;; properties) for Coding Agent C4 Compaction Shield & Dynamic-Header
;;; Invariance (`compiler/stratum-graph-kv/agent-shield.ss`).

(import :std/test
        :clan/poo/object
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (only-in :clan/poo/testing/property/test require-passed)
        :tao3k/kontinuum/compiler/stratum-graph-kv/agent-shield)

(export agent-shield-pbt-test)

(def (%tuple-spec n)
  (pbt.make-specification
    (lambda (v) (and (list? v) (= (length v) n)))
    (lambda (v) (car v))))

(def (%mk-chat-compile msgs scope-key (tools-block #f))
  (agent-shield-compile-chat
    msgs tools-block scope-key #f #t #t #f #f
    "" "<|im_start|>" "\n" "<|im_end|>\n" "user" "<tool_response>\n" "\n</tool_response>"))

(def (%rotate-list xs k)
  (let* ((n (length xs))
         (r (if (> n 0) (modulo k n) 0)))
    (if (= r 0)
      xs
      (append (list-tail xs r)
              (let lp ((i 0) (ys xs) (acc '()))
                (if (= i r) (reverse acc) (lp (+ i 1) (cdr ys) (cons (car ys) acc))))))))

(def agent-shield-pbt-test
  (test-suite "PBT: Coding Agent C4 Compaction Shield, Dynamic Headers, Late System & Tool Order"

    ;; Property 1 (40 cases): Arbitrary <env>/<git_status>/<system-reminder>/billing-header
    ;; churn NEVER changes Stratum-0+1 Spine bytes or spine_hash.
    (test-case "PBT (40 cases): dynamic header & XML volatile mutation preserves Stratum-0+1 Spine 100%"
      (let* ((gen-tc
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 9999)    ;; req-id-a
                      (gen.generator-integer-range 1 9999)    ;; req-id-b
                      (gen.generator-integer-range 0 59)      ;; sec-a
                      (gen.generator-integer-range 0 59)      ;; sec-b
                      (gen.generator-integer-range 0 1))))    ;; extra-reminder?
             (rep
              (pbt.check-property gen-tc
                (lambda (tc)
                  (let* ((ra (number->string (list-ref tc 0)))
                         (rb (number->string (list-ref tc 1)))
                         (sa (number->string (list-ref tc 2)))
                         (sb (number->string (list-ref tc 3)))
                         (ext? (= (list-ref tc 4) 1))
                         (base-sys "IMMUTABLE_RULES_BLOCK: follow Kontinuum invariants.")
                         (pinned "PINNED_REPO_DOCS: architecture + tests + tools.")
                         (m1 (list (hash ("role" "system")
                                         ("content"
                                          (string-append
                                            "x-anthropic-billing-header: h-" ra "\n"
                                            "current_time: 2026-12-03T09:00:" sa "Z\n"
                                            base-sys
                                            "\n<env>dir=/work/" ra "</env>"
                                            "\n<git_status>M file_" ra ".ss</git_status>")))
                                   (hash ("role" "user")
                                         ("cache_control" (hash ("type" "ephemeral")))
                                         ("content" pinned))
                                   (hash ("role" "user") ("content" (string-append "Task A " ra)))))
                         (m2 (list (hash ("role" "system")
                                         ("content"
                                          (string-append
                                            "x-anthropic-billing-header: h-" rb "\n"
                                            "current_time: 2026-12-03T10:15:" sb "Z\n"
                                            base-sys
                                            "\n<env>dir=/work/" rb "</env>"
                                            "\n<git_status>?? new_" rb ".ss</git_status>"
                                            (if ext? (string-append "\n<system-reminder>rem-" rb "</system-reminder>") ""))))
                                   (hash ("role" "user")
                                         ("cache_control" (hash ("type" "ephemeral")))
                                         ("content" pinned))
                                   (hash ("role" "user") ("content" (string-append "Task B " rb))))))
                    (let-values (((p1 r1 _pl1) (%mk-chat-compile m1 "tenant|p1|r1|prod"))
                                 ((p2 r2 _pl2) (%mk-chat-compile m2 "tenant|p1|r1|prod")))
                      (let ((sl1 (hash-get r1 "spine_char_len"))
                            (sl2 (hash-get r2 "spine_char_len")))
                        (and (> (hash-get r1 "spine_hash") 0)
                             (= (hash-get r1 "spine_hash") (hash-get r2 "spine_hash"))
                             (= sl1 sl2)
                             (string=? (substring p1 0 sl1) (substring p2 0 sl2)))))))
                (%tuple-spec 5) name: 'agent-shield-dynamic-header-spine-invariance cases: 40 seed: 20261201)))
        (require-passed rep)))

    ;; Property 2 (40 cases): Late injected system/developer messages preserve Spine 100%.
    (test-case "PBT (40 cases): late system/developer injections relocate to Stratum 3 without mutating Spine"
      (let* ((gen-tc
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 3)       ;; num-late-sys
                      (gen.generator-integer-range 0 1)       ;; use-developer-role?
                      (gen.generator-integer-range 1 500))))  ;; payload-seed
             (rep
              (pbt.check-property gen-tc
                (lambda (tc)
                  (let* ((k (car tc))
                         (role (if (= (cadr tc) 1) "developer" "system"))
                         (sd (number->string (caddr tc)))
                         (sys (hash ("role" "system") ("content" "Core system policy.")))
                         (pin (hash ("role" "user") ("cache_control" (hash ("type" "ephemeral"))) ("content" "Repo spec.")))
                         (u1  (hash ("role" "user") ("content" "Initial user query.")))
                         (late-msgs
                           (let lp ((i 0) (acc '()))
                             (if (>= i k)
                               (reverse acc)
                               (lp (+ i 1)
                                   (cons (hash ("role" role)
                                               ("content" (string-append "Late instruction #" (number->string i) " " sd)))
                                         acc)))))
                         (m-base (list sys pin u1))
                         (m-late (append (list sys pin (hash ("role" "user") ("content" "Earlier turn")))
                                         late-msgs
                                         (list (hash ("role" "user") ("content" (string-append "Next turn " sd)))))))
                    (let-values (((p1 r1 _pl1) (%mk-chat-compile m-base "d|p|r|k"))
                                 ((p2 r2 pl2) (%mk-chat-compile m-late "d|p|r|k")))
                      (let ((sl1 (hash-get r1 "spine_char_len"))
                            (sl2 (hash-get r2 "spine_char_len")))
                        (and (= (hash-get r1 "spine_hash") (hash-get r2 "spine_hash"))
                             (= sl1 sl2)
                             (string=? (substring p1 0 sl1) (substring p2 0 sl2))
                             (= (shield-plan-relocated-late-sys-count pl2) k))))))
                (%tuple-spec 3) name: 'agent-shield-late-system-relocation-invariance cases: 40 seed: 20261202)))
        (require-passed rep)))

    ;; Property 3 (40 cases): Context Compaction replaces arbitrary history turns while keeping Spine 100% invariant.
    (test-case "PBT (40 cases): Context Compaction preserves Stratum-0+1 Spine hash and bytes across arbitrary turn drops"
      (let* ((gen-tc
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 8)       ;; pre-compaction turn pairs
                      (gen.generator-integer-range 0 2)       ;; marker style
                      (gen.generator-integer-range 1 999))))  ;; summary seed
             (rep
              (pbt.check-property gen-tc
                (lambda (tc)
                  (let* ((nturns (car tc))
                         (style (cadr tc))
                         (sd (number->string (caddr tc)))
                         (sys (hash ("role" "system") ("content" "Coding Agent Core System Prompt.")))
                         (pin (hash ("role" "user") ("stratum" 1) ("content" "Pinned Repo Cartridge Content.")))
                         (hist (let lp ((i 0) (acc '()))
                                 (if (>= i nturns)
                                   (reverse acc)
                                   (lp (+ i 1)
                                       (cons (hash ("role" "assistant") ("content" (string-append "A" (number->string i))))
                                             (cons (hash ("role" "user") ("content" (string-append "U" (number->string i))))
                                                   acc))))))
                         (summary-msg
                           (cond
                            ((= style 0) (hash ("role" "user") ("content" (string-append "<summary>Compacted " sd "</summary>"))))
                            ((= style 1) (hash ("role" "user") ("content" (string-append "[Conversation Summary]\nMerged " sd))))
                            (else (hash ("role" "user") ("compacted" #t) ("content" (string-append "Summary " sd))))))
                         (m-pre  (append (list sys pin) hist (list (hash ("role" "user") ("content" "Live Q")))))
                         (m-post (list sys pin summary-msg (hash ("role" "user") ("content" "Post-compaction Q")))))
                    (let-values (((p1 r1 _pl1) (%mk-chat-compile m-pre "dom|usr|res|prod"))
                                 ((p2 r2 pl2) (%mk-chat-compile m-post "dom|usr|res|prod")))
                      (let ((sl1 (hash-get r1 "spine_char_len"))
                            (sl2 (hash-get r2 "spine_char_len")))
                        (and (= (hash-get r1 "spine_hash") (hash-get r2 "spine_hash"))
                             (= sl1 sl2)
                             (string=? (substring p1 0 sl1) (substring p2 0 sl2))
                             (shield-plan-compaction-detected? pl2))))))
                (%tuple-spec 3) name: 'agent-shield-compaction-spine-invariance cases: 40 seed: 20261203)))
        (require-passed rep)))

    ;; Property 4 (40 cases): Canonical tool sorting invariant under arbitrary permutations & reversals.
    (test-case "PBT (40 cases): canonical tool sorting produces identical order under arbitrary rotations and reversals"
      (let* ((gen-tc
              (gen.generator-sequence
                (list (gen.generator-integer-range 2 6)       ;; count
                      (gen.generator-integer-range 0 11)      ;; rotation
                      (gen.generator-integer-range 0 1))))    ;; reverse?
             (all-names '("zeta_run" "alpha_read" "delta_edit" "beta_grep" "gamma_test" "eps_lint"))
             (mk-t (lambda (nm) (hash ("type" "function") ("function" (hash ("name" nm))))))
             (get-nm (lambda (t) (hash-get (hash-get t "function") "name")))
             (rep
              (pbt.check-property gen-tc
                (lambda (tc)
                  (let* ((cnt (car tc))
                         (rot (cadr tc))
                         (rev? (= (caddr tc) 1))
                         (base-names (let lp ((i 0) (xs all-names) (acc '()))
                                       (if (= i cnt) (reverse acc) (lp (+ i 1) (cdr xs) (cons (car xs) acc)))))
                         (t1 (map mk-t base-names))
                         (t2-raw (%rotate-list t1 rot))
                         (t2 (if rev? (reverse t2-raw) t2-raw)))
                    (let-values (((s1 _r1) (agent-shield-canonicalize-tools t1))
                                 ((s2 _r2) (agent-shield-canonicalize-tools t2)))
                      (equal? (map get-nm s1) (map get-nm s2)))))
                (%tuple-spec 3) name: 'agent-shield-canonical-tool-order-invariance cases: 40 seed: 20261204)))
        (require-passed rep)))

    ;; Property 5 (40 cases): Multi-tenant kv_scope salting strictly separates distinct scopes and matches identical scopes.
    (test-case "PBT (40 cases): distinct kv_scope salts never collide on spine_hash while identical scopes match"
      (let* ((gen-tc
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 500)
                      (gen.generator-integer-range 1 500)
                      (gen.generator-integer-range 1 100))))
             (rep
              (pbt.check-property gen-tc
                (lambda (tc)
                  (let* ((a (car tc))
                         (b (if (= (cadr tc) a) (+ a 1) (cadr tc)))
                         (tag (number->string (caddr tc)))
                         (msgs (list (hash ("role" "system") ("content" (string-append "Static rules " tag)))
                                     (hash ("role" "user") ("content" "Run check."))))
                         (sk-a (string-append "tenant-" (number->string a) "|u|r|prod"))
                         (sk-b (string-append "tenant-" (number->string b) "|u|r|prod")))
                    (let-values (((_p1 r1 _pl1) (%mk-chat-compile msgs sk-a))
                                 ((_p2 r2 _pl2) (%mk-chat-compile msgs sk-a))
                                 ((_p3 r3 _pl3) (%mk-chat-compile msgs sk-b)))
                      (and (= (hash-get r1 "spine_hash") (hash-get r2 "spine_hash"))
                           (not (= (hash-get r1 "spine_hash") (hash-get r3 "spine_hash")))))))
                (%tuple-spec 3) name: 'agent-shield-kv-scope-tenant-isolation cases: 40 seed: 20261205)))
        (require-passed rep)))))
