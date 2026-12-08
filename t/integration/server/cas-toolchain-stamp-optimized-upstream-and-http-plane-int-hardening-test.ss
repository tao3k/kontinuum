;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & Red-Team Verification Suite for ADR-0168 (REQ-JPROTO-61..65):
;;;   1. REQ-JPROTO-61: Deterministic `.toolchain.stamp` in `dev/just/build.just`
;;;      eliminates APFS CAS `clonefile` mtime wipes (`0` `[ "{{ smp_gsc_bin }}" -nt`).
;;;   2. REQ-JPROTO-62: Multi-core `-O1 optimize: #t parallelize: #t` True-SMP
;;;      `build-smp-upstream` with `0` `optimize: #f` and `0` `(string=? (substring`
;;;      in `dev/just/build.just`, preserving root `build.ss` <= 60 LOC.
;;;   3. REQ-JPROTO-63: Unified `rc-opt-exact-int` & `rc-any-invalid?` in
;;;      `server/http-plane/route-contract.ss` (deduplicated from streaming serving).
;;;   4. REQ-JPROTO-64: Zero remaining unchecked `(or (hash-get ...) NUM)` integer
;;;      extractions across all `server/http-plane/emmu-*-serving.ss` adapters; live
;;;      adversarial string/float/bool/negative/overflow payloads fail closed with
;;;      deterministic HTTP 400/403 across all 6 hardened adapters.

(import :std/test
        :tao3k/kontinuum/server/http-plane/route-contract
        :tao3k/kontinuum/server/http-plane/emmu-resumable-silicon-serving
        :tao3k/kontinuum/server/http-plane/emmu-streaming-silicon-serving
        :tao3k/kontinuum/server/http-plane/emmu-topology-governor-serving
        :tao3k/kontinuum/server/http-plane/emmu-cluster-quorum-serving
        :tao3k/kontinuum/server/http-plane/emmu-federated-reconciler-serving
        :tao3k/kontinuum/server/http-plane/emmu-distributed-handoff-serving
        :tao3k/kontinuum/server/delta-strata/dag-sealing
        :tao3k/kontinuum/t/integration/server/manifest-contract-test-kit)

(export cas-toolchain-stamp-optimized-upstream-and-http-plane-int-hardening-test)

(def (%read-file-str path)
  (call-with-input-file path
    (lambda (p) (read-line p #f))))

(def (%has-str? hay sub)
  (let ((hlen (string-length hay))
        (nlen (string-length sub)))
    (cond
     ((fx= nlen 0) #t)
     ((fx> nlen hlen) #f)
     (else
      (let ((limit (fx- hlen nlen))
            (c0 (string-ref sub 0)))
        (let lp ((i 0))
          (cond
           ((fx> i limit) #f)
           ((and (char=? (string-ref hay i) c0)
                 (let ml ((j 1))
                   (cond
                    ((fx= j nlen) #t)
                    ((char=? (string-ref hay (fx+ i j)) (string-ref sub j)) (ml (fx+ j 1)))
                    (else #f))))
            #t)
           (else (lp (fx+ i 1))))))))))

(def (%file-loc path)
  (let ((s (%read-file-str path)))
    (let lp ((i 0) (n 0))
      (if (fx>= i (string-length s))
        n
        (lp (fx+ i 1) (if (char=? (string-ref s i) #\newline) (fx+ n 1) n))))))

(def (%has-unchecked-hash-get-int? path)
  ;; Scans parsed Scheme AST for `(or (hash-get <obj> <string>) <number>)`
  (let ((forms (read-file-sexps path)))
    (let walk ((x forms))
      (cond
       ((not (pair? x)) #f)
       ((and (eq? (car x) 'or)
             (pair? (cdr x))
             (pair? (cadr x))
             (eq? (caadr x) 'hash-get)
             (pair? (cddr x))
             (number? (caddr x)))
        #t)
       (else (or (walk (car x)) (walk (cdr x))))))))

(def (%serving-files)
  (filter (lambda (p)
            (and (%has-str? p "/emmu-")
                 (%has-str? p "-serving.ss")))
          (list-files-recursive "server/http-plane" ".ss")))

(def cas-toolchain-stamp-optimized-upstream-and-http-plane-int-hardening-test
  (test-suite "ADR-0168 CAS toolchain stamp, optimized O1 upstream & HTTP-plane int hardening"

    (test-case "REQ-JPROTO-61 & REQ-JPROTO-62: Deterministic .toolchain.stamp and O1 multi-core build-smp-upstream"
      (let ((bjust (%read-file-str "dev/just/build.just"))
            (root-loc (%file-loc "build.ss")))
        (check (<= root-loc 60) => #t)
        (check (%has-str? bjust ".toolchain.stamp") => #t)
        (check (%has-str? bjust "cksum") => #t)
        (check (%has-str? bjust "|opt=O1") => #t)
        (check (%has-str? bjust "-O1 -D___SINGLE_HOST_LIMIT=512") => #t)
        (check (%has-str? bjust "optimize: #t parallelize: #t") => #t)
        ;; Legacy mtime wipe check and unoptimized upstream flags must be completely gone
        (check (%has-str? bjust "-nt \"{{ smp_lib_dir }}/tao3k/kontinuum/csrc/ffi.ssi\"") => #f)
        (check (%has-str? bjust "-nt \"{{ smp_gerbil_path }}/lib/clan/poo/object.ssi\"") => #f)
        (check (%has-str? bjust "optimize: #f") => #f)
        (check (%has-str? bjust "(string=? (substring") => #f)))

    (test-case "REQ-JPROTO-63: Unified route-contract.ss rc-opt-exact-int & rc-any-invalid? contract"
      (let ((h (hash ("ok_zero" 0)
                     ("ok_port" 8080)
                     ("neg" -1)
                     ("ovf" 65536)
                     ("str" "8080")
                     ("flt" 1.5)
                     ("bool" #t))))
        (check (rc-opt-exact-int #f "ok_port" 80 0 +rc-max-port+) => 'invalid)
        (check (rc-opt-exact-int h "missing" 42 0 100) => 42)
        (check (rc-opt-exact-int h "ok_zero" 9 0 +rc-max-u32+) => 0)
        (check (rc-opt-exact-int h "ok_port" 0 0 +rc-max-port+) => 8080)
        (check (rc-opt-exact-int h "neg" 0 0 +rc-max-port+) => 'invalid)
        (check (rc-opt-exact-int h "ovf" 0 0 +rc-max-port+) => 'invalid)
        (check (rc-opt-exact-int h "str" 0 0 +rc-max-port+) => 'invalid)
        (check (rc-opt-exact-int h "flt" 0 0 +rc-max-port+) => 'invalid)
        (check (rc-opt-exact-int h "bool" 0 0 +rc-max-port+) => 'invalid)
        (check (rc-any-invalid? '(0 1 2)) => #f)
        (check (rc-any-invalid? '(0 invalid 2)) => #t))
      ;; Streaming serving no longer duplicates %ssf-opt-int
      (check (%has-str? (%read-file-str "server/http-plane/emmu-streaming-silicon-serving.ss")
                        "%ssf-opt-int")
             => #f))

    (test-case "REQ-JPROTO-64: Zero unchecked (or (hash-get ...) NUM) across all server/http-plane/emmu-*-serving.ss"
      (let ((bad '()))
        (for-each
          (lambda (f)
            (when (%has-unchecked-hash-get-int? f)
              (set! bad (cons f bad))))
          (%serving-files))
        (check bad => '())))

    (test-case "REQ-JPROTO-64: Live adversarial HTTP parameter rejection across all 6 hardened EMMU adapters"
      ;; 1. emmu-resumable-silicon-serving.ss
      (reset-emmu-resumable-silicon-serving!)
      (let-values (((c1 _t1 _b1)
                    (dispatch-emmu-resumable-silicon-route
                      "POST" "/v1/emmu/sessions/silicon-bank/reap"
                      "{\"override_avail_mib\":\"evil\"}"))
                   ((c2 _t2 _b2)
                    (dispatch-emmu-resumable-silicon-route
                      "POST" "/v1/emmu/sessions/silicon-bank/reap"
                      "{\"force_evict_count\":-3}"))
                   ((c3 _t3 _b3)
                    (dispatch-emmu-resumable-silicon-route
                      "POST" "/v1/emmu/sessions/resumable-wave"
                      "{\"tenant_domain\":42,\"n_layers\":\"bad\"}"))
                   ((c4 _t4 _b4)
                    (dispatch-emmu-resumable-silicon-route
                      "POST" "/v1/emmu/sessions/resumable-wave"
                      "{\"tenant_domain\":42,\"vocab_size\":1.5}"))
                   ((c5 _t5 _b5)
                    (dispatch-emmu-resumable-silicon-route
                      "POST" "/v1/emmu/sessions/resumable-wave"
                      "{\"tenant_domain\":\"bad\"}"))
                   ((c6 _t6 _b6)
                    (dispatch-emmu-resumable-silicon-route
                      "POST" "/v1/emmu/sessions/resumable-wave/resume"
                      "{\"tenant_domain\":42,\"checkpoint_id\":\"cp1\",\"override_pressure_level\":99}")))
        (check c1 => 400)
        (check c2 => 400)
        (check c3 => 400)
        (check c4 => 400)
        (check c5 => 403)
        (check c6 => 400))

      ;; 2. emmu-streaming-silicon-serving.ss
      (reset-emmu-streaming-silicon-serving!)
      (let-values (((c1 _t1 _b1)
                    (dispatch-emmu-streaming-silicon-route
                      "POST" "/v1/emmu/sessions/resumable-wave/stream"
                      "{\"tenant_domain\":\"evil\"}"))
                   ((c2 _t2 _b2)
                    (dispatch-emmu-streaming-silicon-route
                      "POST" "/v1/emmu/sessions/resumable-wave/stream"
                      "{\"tenant_domain\":42,\"n_experts\":-4}"))
                   ((c3 _t3 _b3)
                    (dispatch-emmu-streaming-silicon-route
                      "POST" "/v1/emmu/sessions/resumable-wave/resume/stream"
                      "{\"tenant_domain\":1.5,\"checkpoint_id\":\"cp1\",\"resume_cursor\":0}")))
        (check c1 => 403)
        (check c2 => 400)
        (check c3 => 403))

      ;; 3. emmu-topology-governor-serving.ss
      (reset-emmu-topology-governor-serving!)
      (let-values (((c1 _t1 _b1)
                    (dispatch-emmu-topology-governor-route
                      "POST" "/v1/protocols/topology/score-affinity"
                      "{\"tenant_domain\":42,\"peers\":[{\"peer_id\":\"n1\",\"shared_prefix_blocks\":\"bad\"}]}"))
                   ((c2 _t2 _b2)
                    (dispatch-emmu-topology-governor-route
                      "POST" "/v1/protocols/topology/evacuate-sla"
                      "{\"tenant_domain\":42,\"sessions\":[],\"peers\":[],\"capacity_per_peer\":0}"))
                   ((c3 _t3 _b3)
                    (dispatch-emmu-topology-governor-route
                      "POST" "/v1/protocols/topology/evacuate-sla"
                      "{\"tenant_domain\":42,\"sessions\":[{\"session_id\":\"s1\",\"source_port\":70000}],\"peers\":[]}"))
                   ((c4 _t4 _b4)
                    (dispatch-emmu-topology-governor-route
                      "POST" "/v1/protocols/topology/rebalance"
                      "{\"tenant_domain\":42,\"topology_epoch\":1,\"max_peer_load_bps\":8000,\"min_peer_load_bps\":1000,\"now_ms\":1000,\"topology_seal_hex\":\"abc\",\"cooldown_ms\":-5}")))
        (check c1 => 400)
        (check c2 => 400)
        (check c3 => 400)
        (check c4 => 400))

      ;; 4. emmu-cluster-quorum-serving.ss
      (reset-emmu-cluster-quorum-serving!)
      (let-values (((c1 _t1 _b1)
                    (dispatch-emmu-cluster-quorum-route
                      "POST" "/v1/protocols/quorum/lease"
                      "{\"tenant_domain\":42,\"session_id\":\"s1\",\"candidate_node_id\":\"n1\",\"votes_granted\":\"bad\"}"))
                   ((c2 _t2 _b2)
                    (dispatch-emmu-cluster-quorum-route
                      "POST" "/v1/protocols/quorum/circuit/step"
                      "{\"tenant_domain\":42,\"peer_id\":\"n1\",\"event\":\"failure\",\"failure_threshold\":0}"))
                   ((c3 _t3 _b3)
                    (dispatch-emmu-cluster-quorum-route
                      "POST" "/v1/protocols/quorum/tx/step"
                      "{\"tenant_domain\":42,\"tx_id\":\"t1\",\"session_id\":\"s1\",\"quorum_term\":-1}"))
                   ((c4 _t4 _b4)
                    (dispatch-emmu-cluster-quorum-route
                      "POST" "/v1/protocols/quorum/failover-orchestrate"
                      "{\"tenant_domain\":42,\"session_id\":\"s1\",\"source_node_id\":\"n1\",\"source_port\":70000}")))
        (check c1 => 400)
        (check c2 => 400)
        (check c3 => 400)
        (check c4 => 400))

      ;; 5. emmu-federated-reconciler-serving.ss
      (reset-emmu-federated-reconciler-serving!)
      (let-values (((c1 _t1 _b1)
                    (dispatch-emmu-federated-reconciler-route
                      "POST" "/v1/protocols/reconcile/evacuate-batch"
                      "{\"tenant_domain\":42,\"session_ids\":[\"s1\"],\"peers\":[],\"max_sessions_per_peer\":\"bad\"}"))
                   ((c2 _t2 _b2)
                    (dispatch-emmu-federated-reconciler-route
                      "POST" "/v1/protocols/reconcile/split-brain"
                      "{\"tenant_domain\":42,\"session_id\":\"s1\",\"claim_a\":{\"quorum_term\":\"bad\"},\"claim_b\":{\"quorum_term\":1}}")))
        (check c1 => 400)
        (check c2 => 400))

      ;; 6. emmu-distributed-handoff-serving.ss (accept + cache-affinity)
      (let* ((tmp-dir (string-append "/tmp/kont-p98-dhm-" (number->string (##os-getpid))))
             (bnd (make-emmu-distributed-handoff-node-bundle "n-p98" tmp-dir))
             (disp (make-emmu-distributed-node-dispatcher bnd)))
        (try
          (let-values (((c1 _t1 _b1)
                        (disp "POST" "/v1/protocols/handoff/accept"
                              "{\"tenant_domain\":42,\"session_id\":\"s1\",\"source_node_id\":\"n0\",\"source_epoch\":1,\"target_epoch\":2,\"hop_count\":1,\"checkpoint_count\":\"bad\"}"))
                       ((c2 _t2 _b2)
                        (disp "POST" "/v1/routing/cache-affinity"
                              "{\"tenant_domain\":\"evil\"}"))
                       ((c3 _t3 _b3)
                        (disp "POST" "/v1/routing/cache-affinity"
                              "{\"tenant_domain\":0}")))
            (check c1 => 400)
            (check c2 => 403)
            (check c3 => 403))
          (finally
            (release-emmu-distributed-handoff-node-bundle! bnd)))))

    (test-case "REQ-JPROTO-65: Repo-wide ceiling & zero-regression gate printout"
      (let* ((max-res (apply max (map %file-loc (list-files-recursive "runtime/residency" ".ss"))))
             (max-srv (apply max (map %file-loc (list-files-recursive "server" ".ss"))))
             (build-loc (%file-loc "build.ss"))
             (bad-ints (length (filter %has-unchecked-hash-get-int? (%serving-files)))))
        (check (< max-res 800) => #t)
        (check (< max-srv 800) => #t)
        (check (<= build-loc 60) => #t)
        (check bad-ints => 0)
        (displayln "ADR-0168-GATE | build_ss_loc=" build-loc
                   " | unchecked_http_plane_int=" bad-ints
                   " | max_res=" max-res
                   " | max_srv=" max-srv)))))
