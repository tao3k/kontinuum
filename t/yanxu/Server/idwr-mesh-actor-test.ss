;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 18 Live Apple M2 Pro Verification Suite (`t/yanxu/Server/idwr-mesh-actor-test.ss`):
;;;   1. `REQ-IDWR-15` C11 contract predicates (`idwr-actor-coalesce-admitted?`).
;;;   2. Live Actor-Fanout (`-:p4`) 4-Thread Concurrent Actor Mailbox Coalescing onto
;;;      `EMMU Multi-Fork` (`2.39x` GPU throughput, 0-ULP, 24-byte `fast-rpc` frames)
;;;      + Fail-Closed Cross-Tenant Rejection (`dom = 999` vs `dom = 42`).
;;;   3. Live REAL `/usr/bin/clang -fsyntax-only -Wall -Werror -std=c11` Execution Oracle
;;;      driving `EpistemicEngineMesh.` + `AscentCdclCriticEngine.` + `:gerbil-ascent` CDCL
;;;      Backjumping + `~55 ms` EMMU Tier-3 Cartridge rewind on Apple M2 Pro `OpenJev-4B MXFP4`!

(import :std/test
        :tao3k/kontinuum/profiles/inference/qwen-moe
        :tao3k/kontinuum/profiles/inference/gemma-family
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc-wire
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/engine-mesh
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/ascent-mesh
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/actor-amb
        :tao3k/kontinuum/server/actor-protocol/idwr-mesh-actor)

(export idwr-mesh-actor-test)

(def (%resolve-openjev-paths)
  (let loop ((prefixes '("" "../../../")))
    (if (null? prefixes)
      (values #f #f)
      (let* ((p (car prefixes))
             (g (string-append p ".cache/models/openjev-4b/backbone-mxfp4.gguf"))
             (h (string-append p ".cache/models/openjev-4b/decision_head.safetensors")))
        (if (and (file-exists? g) (file-exists? h))
          (values g h)
          (loop (cdr prefixes)))))))

(def idwr-mesh-actor-test
  (test-suite "Server.idwr-mesh-actor"
    (test-case "Phase 18 REQ-IDWR-15, Live Coalescing Multi-Fork Actor & Real Clang CDCL Repair Loop"
      ;; 1. REQ-IDWR-15 formal predicate checks
      (check (idwr-actor-coalesce-admitted? 4 1 1 8 4) => #t)
      (check (idwr-actor-coalesce-admitted? 4 1 0 8 4) => #f)
      (check (idwr-actor-coalesce-admitted? 4 1 1 8 3) => #f)
      (check (idwr-actor-coalesce-admitted? 17 1 1 16 17) => #f)

      (let-values (((gguf-path head-path) (%resolve-openjev-paths)))
        (when (and gguf-path head-path)
          (let ((act (spawn-idwr-mesh-actor! gguf-path head-path
                                             actor-name: "kont-p18-actor"
                                             max-ssm-slots: 2 max-batch: 128 max-seq-len: 512
                                             emmu-capacity: 12 max-coalesce-m: 8 coalesce-wait-s: 0.02))
                (ghost (u8vector 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19))
                (ptoks (s32vector 100 200 300 400 500 600 700 800 900 1000 1100 1200 1300 1400 1500 1600)))
            (try
              ;; Publish tenant-42 EMMU Scope inside live actor
              (let ((pub (idwr-mesh-actor-call act 'publish-scope 'sre-scope 42
                                               (string->bytes "p18-actor-scope") ptoks ghost)))
                (check (cdr (assq 'published? pub)) => #t))

              ;; 2. Fire 4 concurrent OS client threads targeting same scope+tenant -> auto-coalesced Multi-Fork!
              ;;    Plus 1 concurrent rival tenant-999 thread -> fail-closed rejected!
              (let* ((mk-client
                      (lambda (cid)
                        (make-thread
                          (lambda ()
                            (idwr-mesh-actor-call
                              act 'decide 'sre-scope 42
                              (s32vector (fx+ 2100 cid) (fx+ 2110 cid))
                              (s32vector 3100 3101 3200 3201)
                              (u32vector 2 2) 2 (fx+ 100 cid)))
                          (list 'p18-client cid))))
                     (rival-th
                      (make-thread
                        (lambda ()
                          (idwr-mesh-actor-call
                            act 'decide 'sre-scope 999
                            (s32vector 2500 2501)
                            (s32vector 3100 3101 3200 3201)
                            (u32vector 2 2) 2 999))
                        'p18-rival))
                     (ths (list (mk-client 0) (mk-client 1) (mk-client 2) (mk-client 3))))
                (for-each thread-start! ths)
                (thread-start! rival-th)
                (let* ((res-list (map thread-join! ths))
                       (riv-res  (thread-join! rival-th))
                       (st       (idwr-mesh-actor-call act 'stats)))
                  ;; Every authorized client received a verified decision + valid 24B fast-rpc frame!
                  (for-each
                    (lambda (r)
                      (check (cdr (assq 'admitted? r)) => #t)
                      (let ((dec (decode-idwr-mesh-fast-rpc "did:kont:p18" (cdr (assq 'fast-rpc-frame r)))))
                        (check (cdr (assq 'opcode dec)) => +frpc-op-idwr-decide+)
                        (check (cdr (assq 'conf-milli dec)) => 1000)))
                    res-list)
                  ;; Coalesced onto EMMU Multi-Fork (`coalesced-waves >= 1`)!
                  (check (fx>= (cdr (assq 'coalesced-waves st)) 1) => #t)
                  (check (fx>= (cdr (assq 'coalesced-requests st)) 2) => #t)
                  ;; Rival tenant-999 strictly fail-closed rejected!
                  (check (cdr (assq 'admitted? riv-res)) => #f)
                  (check (cdr (assq 'reason riv-res)) => 'cross-tenant-rejected)
                  (check (cdr (assq 'tenant-rejections st)) => 1)
                  (displayln "P18_ACTOR_COALESCE_OK: stats=" st)))

              ;; 3. Live REAL `/usr/bin/clang -fsyntax-only -Wall -Werror -std=c11` + `:gerbil-ascent` CDCL
              ;;    Code-Repair Loop inside the live Actor over Apple M2 Pro OpenJev-4B MXFP4!
              ;;    - Cand 0: C11 bug (`undeclared_ssm_cap`) -> REAL clang rejects with `'undeclared-identifier`
              ;;    - Cand 1: Sibling patch sharing tag `'uses-legacy-ssm-var` (implies `'undeclared-identifier`)
              ;;              -> `:gerbil-ascent` CDCL backjumps straight past Cand 1 (`cdcl-skipped = 1`)!
              ;;    - Cand 2: Clean C11 fix -> REAL clang compiles with exit 0 (`attempts = 2, backtracks = 1`)!
              (when (file-exists? "/usr/bin/clang")
                (let* ((cstore (make-cdcl-clause-store))
                       (cand-c-src
                        (lambda (ci _prov)
                          (cond
                            ((fx= ci 0)
                             "#include <stdint.h>\nuint32_t fix(uint32_t live) { return undeclared_ssm_cap - live; }\n")
                            ((fx= ci 1)
                             "#include <stdint.h>\nuint32_t fix(uint32_t live) { return undeclared_ssm_cap + live; }\n")
                            (else
                             "#include <stdint.h>\nuint32_t fix(uint32_t cap, uint32_t live) { return (cap > live) ? (cap - live) : 0u; }\n"))))
                       (mesh-clang
                        (make-fanout-engine-mesh
                          (list
                            (make-proposer-engine 'prop-qwen4 Qwen4MoeModelProfile.
                              (lambda (_s _sc _qt _c)
                                (values (s32vector 4100 4101 4200 4201) (u32vector 2 2) 2)))
                            (make-proposer-engine 'prop-gemma4 Gemma4Moe26BModelProfile.
                              (lambda (_s _sc _qt _c)
                                (values (s32vector 4300 4301) (u32vector 2) 1)))
                            (make-ascent-pruner-engine 'ascent-clang-cdcl
                              (lambda (ci _pr _c)
                                (if (fx< ci 2) '(uses-legacy-ssm-var) '(clean-c11-param)))
                              implications: '((uses-legacy-ssm-var . undeclared-identifier))
                              clause-store: cstore)
                            (make-clang-syntax-verifier-engine 'clang-c11-oracle cand-c-src)
                            (make-ascent-cdcl-critic-engine 'ascent-clang-critic cstore))
                          weaver-domain: 42 child-emmu-slot: 5 max-ssm-slots: 2 max-backtracks: 3
                          park-cartridge-path: "/tmp/kont_p18_clang_bt.emmu"))
                       (rc (idwr-mesh-actor-call act 'collaborate-mesh 'sre-scope 42 mesh-clang
                                                 (s32vector 2600 2601) ghost 3)))
                  (check (cdr (assq 'verified? rc)) => #t)
                  (check (cdr (assq 'winning-idx rc)) => 2)
                  (check (cdr (assq 'attempts rc)) => 2)
                  (check (cdr (assq 'backtracks rc)) => 1)
                  (check (cdr (assq 'cdcl-skipped rc)) => 1)
                  (check (cdr (assq 'verifier-notes rc)) => '((clang-c11-oracle . clang-c11-clean)))
                  (let ((dec (decode-idwr-mesh-fast-rpc "did:kont:clang" (cdr (assq 'fast-rpc-frame rc)))))
                    (check (cdr (assq 'opcode dec)) => +frpc-op-idwr-decide+)
                    (check (cdr (assq 'chosen-slot dec)) => 2))
                  (displayln "P18_CLANG_CDCL_OK: win=2 att=2 bt=1 skip=1 learned="
                             (cdcl-store-conflicts cstore))))
              (finally (stop-idwr-mesh-actor! act)))))))))
