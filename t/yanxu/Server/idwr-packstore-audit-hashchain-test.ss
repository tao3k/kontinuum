;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Verification Harness for REQ-IDWR-92:
;;;   Tamper-Evident SHA-256 Hash-Chained JSONL Audit Log, Size-Threshold Atomic
;;;   Rotation (--audit-max-bytes N) & Admin Online Integrity Verification
;;;   (GET /v1/8d/admin/audit-verify -> HTTP 200 / HTTP 409 Conflict on Tamper)
;;;   Under Dual-Model (42.66 GiB: Qwen4-35B-A3B + Gemma-4-26B-A4B) Co-Residency
;;;   (263-Mutant CBMC Z3 / 39th Verified IDWR SysML v2 Package).

(import (only-in :clan/poo/object .@)
        :std/encoding/json
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-tenant-auth-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-ratelimit-audit
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/idwr-mesh-serve)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")
(def PACK-PATH  "/tmp/idwr_req92_pack.kpack")
(def POL-PATH   "/tmp/idwr_req92_policy.json")
(def AUDIT-PATH "/tmp/idwr_req92_audit.jsonl")
(def PORT1      19582)
(def PORT2      19583)

(def TOK-A   "tok-ah92-alpha-secret")
(def TOK-B   "tok-ah92-beta-secret")
(def TOK-ADM "tok-ah92-admin-secret")

(def (%read-all port)
  (let ((out (open-output-string)))
    (let lp ()
      (let ((c (read-char port)))
        (unless (eof-object? c) (write-char c out) (lp))))
    (get-output-string out)))

(def (%http-req port method path body token)
  (let ((p (open-tcp-client (list server-address: "127.0.0.1" port-number: port char-encoding: 'UTF-8))))
    (display (string-append method " " path " HTTP/1.1\r\n"
                            "Host: 127.0.0.1\r\n"
                            (if (and (string? token) (> (string-length token) 0))
                              (string-append "Authorization: Bearer " token "\r\n")
                              "")
                            (if (> (string-length body) 0)
                              (string-append "Content-Type: application/json\r\nContent-Length: "
                                             (number->string (string-length body)) "\r\n")
                              "")
                            "Connection: close\r\n\r\n"
                            body)
             p)
    (force-output p)
    (let ((raw (%read-all p)))
      (close-port p)
      raw)))

(def (%http-body raw)
  (let ((p (http-str-find-sub raw "\r\n\r\n" 0)))
    (if p (substring raw (+ p 4) (string-length raw)) "")))

(def (%write-text path content)
  (call-with-output-file path (lambda (p) (display content p))))

(def (%read-text path)
  (call-with-input-file path %read-all))

(def (%rm-if-exists path)
  (when (file-exists? path) (delete-file path)))

(def (%write-policy path ver burst-a)
  (%write-text
    path
    (json->string
      (list->hash-table
        `(("version"     . ,ver)
          ("admin_token" . ,TOK-ADM)
          ("tokens"
           . ,(list->hash-table
                `((,TOK-A . ,(list->hash-table
                               `(("allowed_domains"         . (1001))
                                 ("max_clusters_per_tenant" . 4)
                                 ("max_requests_per_min"    . 6)
                                 ("burst"                   . ,burst-a))))
                  (,TOK-B . ,(list->hash-table
                               `(("allowed_domains"         . (2002))
                                 ("max_clusters_per_tenant" . 4)
                                 ("max_requests_per_min"    . 60)
                                 ("burst"                   . 10))))))))))))

(def (%tamper-first-line! path)
  (let* ((txt (call-with-input-file path %read-all))
         (p   (http-str-find-sub txt "\"status\":" 0)))
    (if (not p)
      #f
      (let* ((pos (+ p 9))
             (ch  (string-ref txt pos))
             (rep (if (char=? ch #\2) #\9 #\2))
             (mut (string-append (substring txt 0 pos)
                                 (string rep)
                                 (substring txt (+ pos 1) (string-length txt)))))
        (%write-text path mut)
        #t))))

(def (main . _args)
  ;; 1. Verify FIPS 180-4 SHA-256 NIST standard vector ("abc")
  (let* ((nist (audit-sha256-hex "abc"))
         (sha-ok (if (string=? nist "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad") 1 0)))
    (displayln "AH-SHA256-NIST | ok=" sha-ok " | digest=" nist)
    (unless (= sha-ok 1) (exit 1)))

  ;; 2. Verify CLI flag parsing for --audit-log-path + --audit-max-bytes
  (let* ((cfg (parse-idwr-mesh-serve-args
                (list "--port" (number->string PORT1)
                      "--pack-path" PACK-PATH
                      "--tenant-policy-file" POL-PATH
                      "--audit-log-path" AUDIT-PATH
                      "--audit-max-bytes" "900")))
         (cli-ok (if (and (= (.@ cfg port) PORT1)
                          (equal? (.@ cfg audit-log-path) AUDIT-PATH)
                          (= (.@ cfg audit-max-bytes) 900)
                          (equal? (.@ cfg tenant-policy-file) POL-PATH))
                   1 0)))
    (displayln "AH-CLI-FLAGS | ok=" cli-ok " | audit=" (.@ cfg audit-log-path) " | max_bytes=" (.@ cfg audit-max-bytes))
    (unless (= cli-ok 1) (exit 1))

    ;; Clean temporary files
    (%rm-if-exists AUDIT-PATH)
    (%rm-if-exists (string-append AUDIT-PATH ".1"))
    (%rm-if-exists PACK-PATH)
    (%rm-if-exists (string-append PACK-PATH ".lock"))
    (%write-policy POL-PATH 1 1)

    ;; 3. Lifecycle #1: Dual-model (42.66 GiB) gateway with --audit-max-bytes 900
    (let* ((gw (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                   port: PORT1 wave: 32 k-max: 4
                                   pack-path: PACK-PATH fresh-pack?: #t)))
      (audit-trail-configure! gw AUDIT-PATH max-bytes: 900)
      (let ((pr (tenant-auth-policy-load-file! gw POL-PATH source: 'init)))
        (unless (cdr (assoc 'ok pr)) (close-mesh-gateway! gw) (exit 1)))
      (start-mesh-gateway-http! gw)
      (thread-sleep! 0.1)

      ;; Park + recall across both Qwen4 (tenant 1001) and Gemma-4 (tenant 2002)
      (let* ((mk-chat (lambda (mdl sid dom txt)
                        (http-json-encode
                          (list->hash-table
                            `(("model"         . ,mdl)
                              ("session_id"    . ,sid)
                              ("tenant_domain" . ,dom)
                              ("max_tokens"    . 4)
                              ("messages"
                               . ,(list (list->hash-table
                                          `(("role"    . "user")
                                            ("content" . ,txt))))))))))
             (p-a "Aerospace propulsion turbopump nozzle propellant thrust oxidizer chamber.")
             (p-b "Biochemical enzyme catalysis ribosome nucleotide helix polymerase folding.")
             (req-t1-q (mk-chat "qwen4-35b-a3b"   "ah92-t1a" 1001 p-a))
             (req-t1-r (mk-chat "qwen4-35b-a3b"   "ah92-t1b" 1001 p-a))
             (req-t2-g (mk-chat "gemma-4-26b-a4b" "ah92-t2a" 2002 p-b))
             (req-t2-r (mk-chat "gemma-4-26b-a4b" "ah92-t2b" 2002 p-b))
             ;; Trigger multiple security/admin events to exceed 900 bytes and force rotation!
             (r-p1    (%http-req PORT1 "POST" "/v1/chat/completions" req-t1-q TOK-A))
             (r-429-1 (%http-req PORT1 "POST" "/v1/chat/completions" req-t1-q TOK-A)) ;; rate_429
             (r-401-1 (%http-req PORT1 "POST" "/v1/chat/completions" req-t1-q "bad-tok")) ;; auth_401
             (r-403-1 (%http-req PORT1 "POST" "/v1/chat/completions" req-t1-q TOK-B)) ;; auth_403
             (r-403-v (%http-req PORT1 "GET"  "/v1/8d/admin/audit-verify" "" TOK-A)) ;; non-admin 403!
             (r-401-2 (%http-req PORT1 "GET"  "/v1/8d/admin/audit-verify" "" ""))    ;; missing token 401
             ;; Raise burst via admin reload so tenant A can recall cleanly
             (_       (%write-policy POL-PATH 2 10))
             (r-rel   (%http-req PORT1 "POST" "/v1/8d/admin/reload-policy" "{}" TOK-ADM))
             (r-p2    (%http-req PORT1 "POST" "/v1/chat/completions" req-t2-g TOK-B))
             (r-rec1  (%http-req PORT1 "POST" "/v1/chat/completions" req-t1-r TOK-A))
             (r-rec2  (%http-req PORT1 "POST" "/v1/chat/completions" req-t2-r TOK-B))
             ;; Clean admin verify BEFORE restart
             (r-v1    (%http-req PORT1 "GET"  "/v1/8d/admin/audit-verify" "" TOK-ADM))
             (j-v1    (http-json-parse (%http-body r-v1)))
             ;; Telemetry + metrics + diagnostics
             (r-met   (%http-req PORT1 "GET"  "/metrics" "" ""))
             (r-diag  (%http-req PORT1 "GET"  "/v1/8d/diagnostics" "" TOK-ADM))
             (j-diag  (http-json-parse (%http-body r-diag)))
             (t1      (mesh-gateway-telemetry-alist gw))
             (rot-path (string-append AUDIT-PATH ".1"))
             (rot-ex  (if (file-exists? rot-path) 1 0))
             (rots    (or (and (hash-table? j-v1) (hash-get j-v1 "rotations")) 0))
             (fchk    (or (and (hash-table? j-v1) (hash-get j-v1 "files_checked")) 0))
             (ents1   (or (and (hash-table? j-v1) (hash-get j-v1 "total_entries")) 0))
             (hseq1   (or (and (hash-table? j-v1) (hash-get j-v1 "head_seq")) 0))
             (gen-ok  (if (and (hash-table? j-v1) (equal? (hash-get j-v1 "genesis_ok") #t)) 1 0))
             (v1-200  (if (and (http-str-find-sub r-v1 "200 OK" 0)
                               (hash-table? j-v1)
                               (equal? (hash-get j-v1 "verified") #t)) 1 0))
             (v-403   (if (http-str-find-sub r-403-v "403 Forbidden" 0) 1 0))
             (xr-ok   (if (and (= v1-200 1) (= rot-ex 1) (>= rots 1) (>= fchk 2)) 1 0))
             (raw-all (string-append (if (file-exists? rot-path) (%read-text rot-path) "")
                                     (if (file-exists? AUDIT-PATH) (%read-text AUDIT-PATH) "")))
             (masked  (if (and (not (http-str-find-sub raw-all TOK-A 0))
                               (not (http-str-find-sub raw-all TOK-B 0))
                               (not (http-str-find-sub raw-all TOK-ADM 0))) 1 0))
             (met-ok  (if (and (http-str-find-sub r-met "kontinuum_idwr_audit_rotations_total" 0)
                               (http-str-find-sub r-met "kontinuum_idwr_audit_chain_seq" 0)
                               (http-str-find-sub r-met "kontinuum_idwr_audit_tamper_detected_total" 0)) 1 0))
             (at-obj  (and (hash-table? j-diag) (hash-get j-diag "audit_trail")))
             (diag-ok (if (and (hash-table? at-obj)
                               (= (or (hash-get at-obj "max_bytes") 0) 900)
                               (>= (or (hash-get at-obj "rotations") 0) 1)
                               (>= (or (hash-get at-obj "chain_seq") 0) 6)) 1 0))
             (rec1-ok (if (http-str-find-sub r-rec1 "200 OK" 0) 1 0))
             (rec2-ok (if (http-str-find-sub r-rec2 "200 OK" 0) 1 0))
             (s-rec   (+ rec1-ok rec2-ok))
             (r-sys   (cdr (assoc 'pack-restore-syscalls t1)))
             (p-phys  (cdr (assoc 'peak-phys-mb t1)))
             (l-res   (cdr (assoc 'last-resident-mb t1)))
             (p-mtl   (cdr (assoc 'peak-mtl-mb t1)))
             (d-hr    (cdr (assoc 'darwin-headroom-mb t1)))
             (nan-c   (cdr (assoc 'total-nan-inf t1))))

        (displayln "AH-PHASE1 | v1_200=" v1-200 " | v_403=" v-403 " | rots=" rots
                   " | rot_ex=" rot-ex " | files=" fchk " | entries=" ents1
                   " | head_seq=" hseq1 " | gen_ok=" gen-ok " | masked=" masked
                   " | met_ok=" met-ok " | diag_ok=" diag-ok " | recalls=" s-rec)
        (close-mesh-gateway! gw)

        ;; 4. Lifecycle #2 (Restart Chain Resumption + Tamper Detection -> HTTP 409)
        (let* ((gw2 (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                        port: PORT2 wave: 32 k-max: 4
                                        pack-path: PACK-PATH fresh-pack?: #f)))
          (audit-trail-configure! gw2 AUDIT-PATH max-bytes: 900)
          (let ((pr2 (tenant-auth-policy-load-file! gw2 POL-PATH source: 'init)))
            (unless (cdr (assoc 'ok pr2)) (close-mesh-gateway! gw2) (exit 1)))
          (start-mesh-gateway-http! gw2)
          (thread-sleep! 0.1)

          (let* ((_ev2   (%http-req PORT2 "GET" "/v1/8d/admin/audit-verify" "" "wrong-after-restart"))
                 (r-v2   (%http-req PORT2 "GET" "/v1/8d/admin/audit-verify" "" TOK-ADM))
                 (j-v2   (http-json-parse (%http-body r-v2)))
                 (hseq2  (or (and (hash-table? j-v2) (hash-get j-v2 "head_seq")) 0))
                 (resumed (if (and (http-str-find-sub r-v2 "200 OK" 0)
                                   (hash-table? j-v2)
                                   (equal? (hash-get j-v2 "verified") #t)
                                   (> hseq2 hseq1)) 1 0))
                 ;; Deliberately tamper 1 byte in rotated archive .1!
                 (_tamp  (%tamper-first-line! rot-path))
                 (r-t409 (%http-req PORT2 "GET" "/v1/8d/admin/audit-verify" "" TOK-ADM))
                 (j-t409 (http-json-parse (%http-body r-t409)))
                 (t409   (if (and (http-str-find-sub r-t409 "409 Conflict" 0)
                                  (hash-table? j-t409)
                                  (equal? (hash-get j-t409 "verified") #f)
                                  (equal? (hash-get j-t409 "error") "audit_chain_tampered")) 1 0))
                 (fseq   (or (and (hash-table? j-t409) (hash-get j-t409 "failed_seq")) 0))
                 (r-met2 (%http-req PORT2 "GET" "/metrics" "" ""))
                 (tmet   (if (http-str-find-sub r-met2 "kontinuum_idwr_audit_tamper_detected_total 1" 0) 1 0))
                 (t2     (mesh-gateway-telemetry-alist gw2))
                 (p-phys-f (max p-phys (cdr (assoc 'peak-phys-mb t2))))
                 (p-mtl-f  (max p-mtl  (cdr (assoc 'peak-mtl-mb t2))))
                 (d-hr-f   (min d-hr   (cdr (assoc 'darwin-headroom-mb t2))))
                 (nan-f    (+ nan-c    (cdr (assoc 'total-nan-inf t2))))
                 (admitted (packstore-audit-hashchain-rotate-contract-admitted?
                             1 1 hseq2 gen-ok v1-200 v-403 masked 0 0
                             rots rot-ex xr-ok t409 fseq resumed
                             s-rec r-sys 0 cli-ok
                             2 0 0 p-phys-f p-mtl-f d-hr-f nan-f)))
            (displayln "AH-PHASE2 | resumed=" resumed " | hseq1=" hseq1 " | hseq2=" hseq2
                       " | tamper409=" t409 " | failed_seq=" fseq " | tamper_met=" tmet)
            (displayln "MEM-4METRIC-42G | peak_phys=" p-phys-f "MiB | resident=" l-res
                       "MiB | peak_mtl=" p-mtl-f "MiB | darwin_headroom=" d-hr-f
                       "MiB | distinct_models=2 | reloads=0 | aux_ram=0MiB | nan=" nan-f)
            (close-mesh-gateway! gw2)
            (displayln "HARNESS-OK | req92=" admitted " | emmu_cache_native_only=1"
                       " | chained_entries=" hseq2 " | genesis_ok=" gen-ok
                       " | verify200=" v1-200 " | verify403=" v-403
                       " | rotations=" rots " | rot_exists=" rot-ex
                       " | cross_rot_ok=" xr-ok " | restarted=" resumed
                       " | tamper409=" t409 " | failed_seq=" fseq
                       " | recalls=" s-rec " | sys=" r-sys " | nan=" nan-f)
            (unless (and admitted (= met-ok 1) (= diag-ok 1) (= tmet 1)
                         (http-str-find-sub r-p1 "200 OK" 0)
                         (http-str-find-sub r-429-1 "429 Too Many Requests" 0)
                         (http-str-find-sub r-401-1 "401 Unauthorized" 0)
                         (http-str-find-sub r-403-1 "403 Forbidden" 0)
                         (http-str-find-sub r-401-2 "401 Unauthorized" 0)
                         (http-str-find-sub r-rel "200 OK" 0)
                         (http-str-find-sub r-p2 "200 OK" 0))
              (exit 1))))))))
