;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0014 Stage B unit qualification for `server/trust-governance.ss`
;;; (direct upstream `tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-trust-lattice`
;;; 4-tuple Governed KV Prefix Admission + 5-Level Trust Lattice + RestrictionEnvelope).

(import :std/test
        :tao3k/kontinuum/server/trust-governance)

(export trust-governance-test)

(def trust-governance-test
  (test-suite "ADR-0014 Stage B: Upstream Trust Lattice & 4-Tuple Governed KV Prefix Admission"
    (test-case "4-tuple KV prefix admission blocks cross-domain, cross-principal, and restriction mismatch"
      (reset-trust-governance-metrics!)
      (let* ((g-a1 (parse-and-evaluate-trust-governance
                     (hash ("governance" (hash ("domain" "org-alpha") ("principal" "alice")
                                               ("restriction_digest" "sha256:r1"))))
                     "1:0:1:16"))
             (g-a1-same (parse-and-evaluate-trust-governance
                          (hash ("governance" (hash ("domain" "org-alpha") ("principal" "alice")
                                                    ("restriction_digest" "sha256:r1"))))
                          "1:0:1:16"))
             (g-dom (parse-and-evaluate-trust-governance
                      (hash ("governance" (hash ("domain" "org-beta") ("principal" "alice")
                                                ("restriction_digest" "sha256:r1"))))
                      "1:0:1:16"))
             (g-prin (parse-and-evaluate-trust-governance
                       (hash ("governance" (hash ("domain" "org-alpha") ("principal" "bob")
                                                 ("restriction_digest" "sha256:r1"))))
                       "1:0:1:16"))
             (g-rest (parse-and-evaluate-trust-governance
                       (hash ("governance" (hash ("domain" "org-alpha") ("principal" "alice")
                                                 ("restriction_digest" "sha256:r2"))))
                       "1:0:1:16")))
        (let-values (((ok? rsn) (governed-kv-prefix-admit g-a1 g-a1-same)))
          (check ok? => #t)
          (check rsn => "isolated-prefix-reusable"))
        (let-values (((ok? rsn) (governed-kv-prefix-admit g-a1 g-dom)))
          (check ok? => #f)
          (check rsn => "cross-domain-kv-blocked"))
        (let-values (((ok? rsn) (governed-kv-prefix-admit g-a1 g-prin)))
          (check ok? => #f)
          (check rsn => "cross-principal-kv-blocked"))
        (let-values (((ok? rsn) (governed-kv-prefix-admit g-a1 g-rest)))
          (check ok? => #f)
          (check rsn => "restriction-mismatch-kv-blocked"))
        (let ((m (trust-governance-metrics)))
          (check (hash-get m "kv_prefix_admitted") => 1)
          (check (hash-get m "kv_prefix_blocked_domain") => 1)
          (check (hash-get m "kv_prefix_blocked_principal") => 1)
          (check (hash-get m "kv_prefix_blocked_restriction") => 1))))

    (test-case "5-level Trust Lattice denies unendorsed escalation & self-endorsement; admits independent endorsement"
      (let* ((g-unend (parse-and-evaluate-trust-governance
                        (hash ("governance" (hash ("domain" "org-alpha") ("principal" "alice")
                                                  ("origin_role" "untrusted-data")
                                                  ("requested_role" "system-policy")
                                                  ("content_digest" "sha256:doc1")
                                                  ("live_cut" "cut-1")
                                                  ("proposer" "agent-a"))))
                        "1:0:1:16"))
             (g-self (parse-and-evaluate-trust-governance
                       (hash ("governance" (hash ("domain" "org-alpha") ("principal" "alice")
                                                 ("origin_role" "untrusted-data")
                                                 ("requested_role" "observed-fact")
                                                 ("content_digest" "sha256:doc1")
                                                 ("live_cut" "cut-1")
                                                 ("proposer" "agent-a")
                                                 ("endorsement" (hash ("proposer" "agent-a")
                                                                      ("endorser" "agent-a")
                                                                      ("bound_cut" "cut-1")
                                                                      ("content_digest" "sha256:doc1")
                                                                      ("target_role" "observed-fact"))))))
                       "1:0:1:16"))
             (g-ok (parse-and-evaluate-trust-governance
                     (hash ("governance" (hash ("domain" "org-alpha") ("principal" "alice")
                                               ("origin_role" "untrusted-data")
                                               ("requested_role" "observed-fact")
                                               ("content_digest" "sha256:doc1")
                                               ("live_cut" "cut-1")
                                               ("proposer" "agent-a")
                                               ("endorsement" (hash ("proposer" "agent-a")
                                                                    ("endorser" "auditor-b")
                                                                    ("bound_cut" "cut-1")
                                                                    ("content_digest" "sha256:doc1")
                                                                    ("target_role" "observed-fact"))))))
                     "1:0:1:16"))
             (g-ceil (parse-and-evaluate-trust-governance
                       (hash ("governance" (hash ("domain" "org-alpha") ("principal" "alice")
                                                 ("origin_role" "system-policy")
                                                 ("requested_role" "system-policy")
                                                 ("restriction_envelope"
                                                  (hash ("domain" "org-alpha")
                                                        ("readers" '("alice"))
                                                        ("destinations" '("internal"))
                                                        ("capabilities" '("read"))
                                                        ("lease_start" 0)
                                                        ("lease_end" 999999)
                                                        ("trust_ceiling" "user-intent")
                                                        ("obligations" '("audit")))))))
                       "1:0:1:16")))
        (check (kv-isolation-context-trust-admitted? g-unend) => #f)
        (check (kv-isolation-context-trust-reason g-unend) => "unendorsed-trust-escalation")
        (check (kv-isolation-context-trust-admitted? g-self) => #f)
        (check (kv-isolation-context-trust-reason g-self) => "self-endorsement-forbidden")
        (check (kv-isolation-context-trust-admitted? g-ok) => #t)
        (check (kv-isolation-context-trust-reason g-ok) => "endorsed-promotion")
        (check (kv-isolation-context-effective-role g-ok) => 'observed-fact)
        (check (string-prefix? "sha256:" (kv-isolation-context-endorsement-digest g-ok)) => #t)
        (check (kv-isolation-context-trust-admitted? g-ceil) => #f)
        (check (kv-isolation-context-trust-reason g-ceil) => "exceeds-envelope-trust-ceiling")
        (check (string-prefix? "sha256:" (kv-isolation-context-restriction-digest g-ceil)) => #t)))))
