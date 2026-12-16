;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Anti-Confirmation-Bias ITF Differential Conformance Oracle:
;;; Replays concrete Quint ITF JSON trajectories generated from
;;; `dev/proofs/quint/emmu_kv_tier_disk_store_persistence_spec.qnt`
;;; directly against REAL production Gerbil Scheme modules:
;;;   - `:tao3k/kontinuum/runtime/emmu-kv/tier-disk-store`
;;;   - `:tao3k/kontinuum/std/lease/emmu-slab-arena`
;;;
;;; Executes real filesystem puts, LRU evictions, in-place byte corruptions,
;;; POSIX symlink swaps, unlinks, SHA-256 verified loads, HBM slab custody,
;;; and exact-once atomic store close.

(import :std/os/pid
        (only-in :std/encoding/json/util read-json json->alist)
        (only-in :tao3k/kontinuum/std/contracts/protocols engine-contract-admissible?)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/emmu-kv/tier-disk-store)

(def +n-keys+      4)
(def +bpb+         4096)
(def +entry-bytes+ 4160)
(def +max-bytes+   8320)
(def +tpb+         16)

(def (jref obj key (default #f))
  (let* ((al (if (pair? obj) obj (json->alist obj)))
         (p  (assoc key al)))
    (if p (cdr p) default)))

(def (itf-int x)
  (cond
    ((integer? x) x)
    ((or (pair? x) (object? x))
     (let ((bi (jref x "#bigint" #f)))
       (if bi (string->number bi) (error "Unexpected ITF int object" x))))
    (else (error "Expected ITF int" x))))

(def (itf-map-vec obj key n default)
  (let* ((m     (jref obj key))
         (pairs (if (or (pair? m) (object? m)) (jref m "#map" '()) '()))
         (vec   (make-vector n default)))
    (for-each
     (lambda (kv)
       (let ((k (itf-int (car kv)))
             (v (cadr kv)))
         (when (and (fx>= k 0) (fx< k n))
           (vector-set! vec k (if (or (boolean? v) (string? v)) v (itf-int v))))))
     pairs)
    vec))

(def (rm-rf! path)
  (when (with-catch (lambda (_) #f) (lambda () (and (file-info path #f) #t)))
    (let ((p (open-process (list path: "/bin/rm" arguments: (list "-rf" path)))))
      (process-status p)
      (close-port p))))

(def (count-tmp-files dir)
  (let ((cnt 0))
    (with-catch void
      (lambda ()
        (for-each
         (lambda (fn)
           (let ((full (string-append dir "/" fn)))
             (cond
               ((string-prefix? ".tmp." fn) (set! cnt (fx+ cnt 1)))
               ((let ((fi (with-catch (lambda (_) #f) (lambda () (file-info full #f)))))
                  (and fi (eq? (file-info-type fi) 'directory)))
                (set! cnt (fx+ cnt (count-tmp-files full)))))))
         (directory-files dir))))
    cnt))

(def (mk-key-u8 k)
  (let ((u (make-u8vector 32 0)))
    (let lp ((i 0))
      (when (fx< i 32)
        (u8vector-set! u i (fxand (fx+ (fx* k 37) (fx* i 13) 7) 255))
        (lp (fx+ i 1))))
    u))

(def (mk-payload-u8 k)
  (let ((u (make-u8vector +bpb+ 0)))
    (let lp ((i 0))
      (when (fx< i +bpb+)
        (u8vector-set! u i (fxand (fx+ (fx* k 53) (fxmodulo i 251) 11) 255))
        (lp (fx+ i 1))))
    u))

(def (entry-path dir khex)
  (string-append dir "/" (substring khex 0 2) "/" khex ".kslab"))

(def (ensure-parent-dir! dir khex)
  (let ((sdir (string-append dir "/" (substring khex 0 2))))
    (with-catch void (lambda () (create-directory* sdir)))))

(def (unlink-any! path)
  (with-catch void (lambda () (delete-file path))))

(def (tamper-fs! dir decoy-path khex new-kind)
  (let ((path (entry-path dir khex)))
    (cond
      ((string=? new-kind "missing")
       (unlink-any! path))
      ((string=? new-kind "regular_corrupt")
       (ensure-parent-dir! dir khex)
       (unlink-any! path)
       ;; Write an exact-size (4160-byte) regular file with corrupted reserved word / payload!
       (call-with-output-file [path: path create: 'maybe truncate: #t]
         (lambda (p)
           (let ((bad (make-u8vector +entry-bytes+ 99)))
             (subu8vector-move! (string->bytes "KONTSLB1") 0 8 bad 0)
             (u8vector-set! bad 28 1) ;; nonzero reserved word & invalid SHA-256
             (write-subu8vector bad 0 +entry-bytes+ p)
             (force-output p)))))
      ((string=? new-kind "symlink")
       (ensure-parent-dir! dir khex)
       (unlink-any! path)
       (create-symbolic-link decoy-path path))
      (else (error "Unknown tamper kind" new-kind)))))

(def (count-positive-vec v)
  (let ((n (vector-length v)))
    (let lp ((i 0) (c 0))
      (if (fx>= i n)
        c
        (lp (fx+ i 1) (if (fx> (vector-ref v i) 0) (fx+ c 1) c))))))

(def (find-tick-key prev-ticks cur-ticks target-tick)
  (let lp ((k 0))
    (cond
      ((fx>= k +n-keys+) #f)
      ((and (fx= (vector-ref cur-ticks k) target-tick)
            (not (fx= (vector-ref prev-ticks k) target-tick)))
       k)
      (else (lp (fx+ k 1))))))

(def (find-tampered-key prev-dk cur-dk)
  (let lp ((k 0))
    (cond
      ((fx>= k +n-keys+) #f)
      ((not (string=? (vector-ref prev-dk k) (vector-ref cur-dk k))) k)
      (else (lp (fx+ k 1))))))

(def (find-reconciled-key prev-idx cur-idx)
  (let lp ((k 0))
    (cond
      ((fx>= k +n-keys+) #f)
      ((and (fx> (vector-ref prev-idx k) 0) (fx= (vector-ref cur-idx k) 0)) k)
      (else (lp (fx+ k 1))))))

(def (find-kind-key dk pred)
  (let lp ((k 0))
    (cond
      ((fx>= k +n-keys+) #f)
      ((pred (vector-ref dk k)) k)
      (else (lp (fx+ k 1))))))

(def (assert-store-match! step-idx st dir arena cur)
  (let* ((exp-closed  (jref cur "closed"))
         (exp-used    (itf-int (jref cur "usedBytes")))
         (exp-idx     (itf-map-vec cur "indexBytes" +n-keys+ 0))
         (exp-cnt     (count-positive-vec exp-idx))
         (exp-evict   (itf-int (jref cur "evictions")))
         (exp-corrupt (itf-int (jref cur "corruptRejects")))
         (exp-hbm     (itf-int (jref cur "hbmLive")))
         (act-open    (emmu-disk-store-open? st))
         (act-used    (emmu-disk-store-used-bytes st))
         (act-idxsum  (emmu-disk-store-index-bytes st))
         (act-cnt     (emmu-disk-store-entry-count st))
         (act-evict   (emmu-disk-store-evictions st))
         (act-corrupt (emmu-disk-store-corrupt-rejects st))
         (act-tmps    (count-tmp-files dir))
         (act-hbm     (emmu-arena-live-blocks arena)))
    (unless (eq? (not exp-closed) act-open)
      (error "CONFORMANCE_DISK_OPEN_MISMATCH" step-idx exp-closed act-open))
    (unless (and (fx= act-used exp-used) (fx= act-idxsum exp-used))
      (error "CONFORMANCE_DISK_USED_BYTES_MISMATCH" step-idx exp-used act-used act-idxsum))
    (unless (fx<= act-used +max-bytes+)
      (error "CONFORMANCE_DISK_BUDGET_EXCEEDED" step-idx act-used +max-bytes+))
    (unless (fx= act-cnt exp-cnt)
      (error "CONFORMANCE_DISK_ENTRY_COUNT_MISMATCH" step-idx exp-cnt act-cnt))
    (unless (fx= act-evict exp-evict)
      (error "CONFORMANCE_DISK_EVICTIONS_MISMATCH" step-idx exp-evict act-evict))
    (unless (fx= act-corrupt exp-corrupt)
      (error "CONFORMANCE_DISK_CORRUPT_REJECTS_MISMATCH" step-idx exp-corrupt act-corrupt))
    (unless (fx= act-tmps 0)
      (error "CONFORMANCE_DISK_ORPHAN_TMP_FILES" step-idx act-tmps))
    (unless (fx= act-hbm exp-hbm)
      (error "CONFORMANCE_DISK_HBM_LIVE_MISMATCH" step-idx exp-hbm act-hbm))))

(def (probe-inplace-corruption-self-heal! tag)
  (let* ((dir   (string-append "/tmp/kont-disk-probe-" tag))
         (arena (emmu-arena-create 8 +bpb+))
         (k     (mk-key-u8 0))
         (khex  (hex-encode k))
         (p     (entry-path dir khex))
         (pl    (mk-payload-u8 0))
         (bid   (emmu-slab-alloc! arena))
         (_     (emmu-slab-write-bytes! arena bid pl 0 +bpb+))
         (bids  (make-s32vector 1 bid))
         (seq   (emmu-seq-assemble-from-blocks arena 1 bids 1)))
    (create-directory* dir)
    (let ((st (emmu-disk-store-create dir +max-bytes+ +bpb+ 1 0 +tpb+)))
      (unwind-protect
        (begin
          (unless (fx= (emmu-disk-store-put-block-keyed! st seq 0 k 0) 1)
            (error "CONFORMANCE_DISK_PROBE_INIT_PUT_FAILED"))
          ;; Tamper in-place with identical file length (4160 bytes) and bad reserved word/SHA-256.
          (tamper-fs! dir (string-append dir "/decoy") khex "regular_corrupt")
          ;; Re-putting the healthy block MUST self-heal (return 1, NOT dedup 0) and restore valid data.
          (let ((rc2 (emmu-disk-store-put-block-keyed! st seq 0 k 0)))
            (unless (fx= rc2 1)
              (error "CONFORMANCE_DISK_INPLACE_CORRUPT_NOT_SELF_HEALED" rc2)))
          (let ((lbid (emmu-disk-store-load-block-keyed! st arena k 0)))
            (unless (fx>= lbid 0)
              (error "CONFORMANCE_DISK_SELF_HEAL_LOAD_FAILED" lbid))
            (unwind-protect
              (let ((rd (make-u8vector +bpb+ 0)))
                (emmu-slab-read-bytes! arena lbid rd 0 +bpb+)
                (unless (equal? rd pl)
                  (error "CONFORMANCE_DISK_SELF_HEAL_PAYLOAD_MISMATCH")))
              (emmu-slab-release! arena lbid)))
          ;; Close and reopen from disk: must recover lowercase hex shard (`0-9`/`a-f`) and ignore non-hex decoy!
          (let* ((k-af  (make-u8vector 32 #xAB))
                 (khex2 (hex-encode k-af))
                 (bad-p (string-append dir "/ab/not-valid-hex.kslab")))
            (unless (fx= (emmu-disk-store-put-block-keyed! st seq 0 k-af 0) 1)
              (error "CONFORMANCE_DISK_REOPEN_PUT_AF_FAILED"))
            (call-with-output-file [path: bad-p create: 'maybe truncate: #t]
              (lambda (p) (write-subu8vector (make-u8vector +entry-bytes+ 7) 0 +entry-bytes+ p)))
            (emmu-disk-store-destroy! st)
            (let ((st2 (emmu-disk-store-create dir +max-bytes+ +bpb+ 1 0 +tpb+)))
              (unwind-protect
                (unless (fx= (emmu-disk-store-entry-count st2) 2)
                  (error "CONFORMANCE_DISK_REOPEN_HEX_RECOVERY_MISMATCH"
                         (emmu-disk-store-entry-count st2)))
                (emmu-disk-store-destroy! st2)))))
        (begin
          (emmu-disk-store-destroy! st)
          (emmu-seq-release-all! seq)
          (emmu-arena-destroy! arena)
          (rm-rf! dir))))))

(def (replay-trace! path)
  (let* ((doc      (call-with-input-file path read-json))
         (states   (jref doc "states"))
         (n-states (length states)))
    (when (fx< n-states 1)
      (error "Empty ITF trace" path))
    (let* ((tag        (string-append (number->string (getpid)) "-"
                                      (number->string (inexact->exact (floor (* 1000000 (time->seconds (current-time))))))))
           (dir        (string-append "/tmp/kont-disk-itf-" tag))
           (decoy-path (string-append dir "/decoy-target.bin"))
           (keys       (make-vector +n-keys+ #f))
           (khexs      (make-vector +n-keys+ #f))
           (payloads   (make-vector +n-keys+ #f))
           (live-bids  '())
           (arena      (emmu-arena-create 32 +bpb+))
           (put-arena  (emmu-arena-create 8 +bpb+)))
      (let lp ((k 0))
        (when (fx< k +n-keys+)
          (let ((ku (mk-key-u8 k)))
            (vector-set! keys k ku)
            (vector-set! khexs k (hex-encode ku))
            (vector-set! payloads k (mk-payload-u8 k)))
          (lp (fx+ k 1))))
      (create-directory* dir)
      (call-with-output-file [path: decoy-path create: 'maybe truncate: #t]
        (lambda (p)
          (let ((b (make-u8vector +entry-bytes+ 42)))
            (write-subu8vector b 0 +entry-bytes+ p))))
      (let ((st (emmu-disk-store-create dir +max-bytes+ +bpb+ 1 0 +tpb+)))
        (unless (emmu-disk-store? st)
          (error "CONFORMANCE_DISK_CREATE_FAILED" dir))
        (unwind-protect
          (begin
            (assert-store-match! 0 st dir arena (car states))
            (let loop ((idx 1) (prev (car states)) (rest (cdr states)))
              (unless (null? rest)
                (let* ((cur          (car rest))
                       (p-closed     (jref prev "closed"))
                       (c-closed     (jref cur "closed"))
                       (p-in-flight  (itf-int (jref prev "inFlightTmps")))
                       (c-in-flight  (itf-int (jref cur "inFlightTmps")))
                       (p-clock      (itf-int (jref prev "lruClock")))
                       (c-clock      (itf-int (jref cur "lruClock")))
                       (p-hbm        (itf-int (jref prev "hbmLive")))
                       (c-hbm        (itf-int (jref cur "hbmLive")))
                       (p-corrupt    (itf-int (jref prev "corruptRejects")))
                       (c-corrupt    (itf-int (jref cur "corruptRejects")))
                       (p-used       (itf-int (jref prev "usedBytes")))
                       (c-used       (itf-int (jref cur "usedBytes")))
                       (p-idx        (itf-map-vec prev "indexBytes" +n-keys+ 0))
                       (c-idx        (itf-map-vec cur "indexBytes" +n-keys+ 0))
                       (p-ticks      (itf-map-vec prev "indexTick" +n-keys+ 0))
                       (c-ticks      (itf-map-vec cur "indexTick" +n-keys+ 0))
                       (p-dk         (itf-map-vec prev "diskKind" +n-keys+ "missing"))
                       (c-dk         (itf-map-vec cur "diskKind" +n-keys+ "missing")))
                  (cond
                    ;; 1. Exact-once close transition
                    ((and (not p-closed) c-closed)
                     (emmu-disk-store-destroy! st)
                     (when (fx>= (emmu-disk-store-load-block-keyed! st arena (vector-ref keys 0) 0) 0)
                       (error "CONFORMANCE_DISK_POST_CLOSE_LOAD_SUCCEEDED" idx)))

                    ;; 2. Idempotent destroy while already closed
                    ((and p-closed c-closed)
                     (emmu-disk-store-destroy! st))

                    ;; 3. Staged put commit (inFlightTmps--, lruClock++)
                    ((and (fx= c-in-flight (fx- p-in-flight 1))
                          (fx= c-clock (fx+ p-clock 1)))
                     (let ((k (find-tick-key p-ticks c-ticks c-clock)))
                       (when k
                         (let* ((bid (emmu-slab-alloc! put-arena))
                                (wr  (emmu-slab-write-bytes! put-arena bid (vector-ref payloads k) 0 +bpb+))
                                (bids (make-s32vector 1 bid))
                                (seq (emmu-seq-assemble-from-blocks put-arena 1 bids 1)))
                           (unless (and (fx>= bid 0) (fx>= wr 0) seq)
                             (error "CONFORMANCE_DISK_TEMP_SEQ_SETUP_FAILED" idx k))
                           (unwind-protect
                             (let* ((rc (emmu-disk-store-put-block-keyed! st seq 0 (vector-ref keys k) 0))
                                    (was-dedup (and (fx> (vector-ref p-idx k) 0)
                                                    (string=? (vector-ref p-dk k) "regular_valid"))))
                               (if was-dedup
                                 (unless (fx= rc 0)
                                   (error "CONFORMANCE_DISK_EXPECTED_DEDUP" idx k rc))
                                 (unless (fx= rc 1)
                                   (error "CONFORMANCE_DISK_EXPECTED_STORE_OR_SELF_HEAL"
                                          idx k (vector-ref p-dk k) rc))))
                             (emmu-seq-release-all! seq))))))

                    ;; 4. Adversarial filesystem tamper (missing / regular_corrupt / symlink)
                    ((and (fx= c-in-flight p-in-flight)
                          (fx= c-clock p-clock)
                          (fx= c-hbm p-hbm)
                          (fx= c-corrupt p-corrupt)
                          (find-tampered-key p-dk c-dk))
                     => (lambda (k)
                          (tamper-fs! dir decoy-path (vector-ref khexs k) (vector-ref c-dk k))))

                    ;; 5. Corrupt or symlink load rejection (corruptRejects++)
                    ((fx= c-corrupt (fx+ p-corrupt 1))
                     (let ((k (or (find-reconciled-key p-idx c-idx)
                                  (find-kind-key p-dk (lambda (d)
                                                        (or (string=? d "regular_corrupt")
                                                            (string=? d "symlink")))))))
                       (unless k
                         (error "CONFORMANCE_DISK_NO_CORRUPT_KEY_FOUND" idx))
                       (let ((rc (emmu-disk-store-load-block-keyed! st arena (vector-ref keys k) 0)))
                         (unless (fx= rc -2)
                           (error "CONFORMANCE_DISK_EXPECTED_CORRUPT_REJECT" idx k rc)))))

                    ;; 6. Valid block load into HBM arena (hbmLive++)
                    ((fx= c-hbm (fx+ p-hbm 1))
                     (let ((k (or (and (fx= c-clock (fx+ p-clock 1))
                                       (find-tick-key p-ticks c-ticks c-clock))
                                  (find-kind-key p-dk (lambda (d) (string=? d "regular_valid"))))))
                       (unless k
                         (error "CONFORMANCE_DISK_NO_VALID_KEY_FOUND" idx))
                       (let ((bid (emmu-disk-store-load-block-keyed! st arena (vector-ref keys k) 0)))
                         (unless (fx>= bid 0)
                           (error "CONFORMANCE_DISK_EXPECTED_LOAD_HIT" idx k bid))
                         (let* ((rd-buf (make-u8vector +bpb+ 0))
                                (rd-rc  (emmu-slab-read-bytes! arena bid rd-buf 0 +bpb+)))
                           (unless (and (fx>= rd-rc 0) (equal? rd-buf (vector-ref payloads k)))
                             (error "CONFORMANCE_DISK_PAYLOAD_CORRUPTION" idx k rd-rc)))
                         (set! live-bids (cons bid live-bids)))))

                    ;; 7. Stale missing key load reconciliation (usedBytes--)
                    ((and (fx< c-used p-used) (not c-closed))
                     (let ((k (find-reconciled-key p-idx c-idx)))
                       (when k
                         (let ((rc (emmu-disk-store-load-block-keyed! st arena (vector-ref keys k) 0)))
                           (unless (fx= rc -1)
                             (error "CONFORMANCE_DISK_EXPECTED_MISSING_RECONCILE" idx k rc))))))

                    ;; 8. Caller releases a previously loaded HBM slab (hbmLive--)
                    ((fx= c-hbm (fx- p-hbm 1))
                     (when (null? live-bids)
                       (error "CONFORMANCE_DISK_EMPTY_LIVE_BIDS" idx))
                     (let ((bid (car live-bids)))
                       (set! live-bids (cdr live-bids))
                       (emmu-slab-release! arena bid)))

                    ;; 9. stageTempBegin / stageTempAbortClean / writeOk=false no-ops on live store
                    (else (void)))
                  (assert-store-match! idx st dir arena cur)
                  (loop (fx+ idx 1) cur (cdr rest))))))
          (begin
            (for-each (lambda (bid) (emmu-slab-release! arena bid)) live-bids)
            (emmu-disk-store-destroy! st)
            (emmu-arena-destroy! arena)
            (emmu-arena-destroy! put-arena)
            (rm-rf! dir))))
      (probe-inplace-corruption-self-heal! tag)
      ;; Exercise chain-key max-blocks<=0 fail-closed guard and put-seq-prefix! fxmin truncation.
      (let* ((pdir  (string-append "/tmp/kontinuum-disk-prefix-" tag))
             (pa    (emmu-arena-create 4 +bpb+))
             (pseq  (emmu-seq-create pa 2)))
        (create-directory* pdir)
        (let ((pst (emmu-disk-store-create pdir +max-bytes+ +bpb+ +tpb+ 1 0)))
          (unwind-protect
            (let* ((b0 (emmu-seq-append-new-block! pseq))
                   (b1 (emmu-seq-append-new-block! pseq))
                   (_  (emmu-slab-write-bytes! pa b0 (make-u8vector +bpb+ 11) 0 +bpb+))
                   (_  (emmu-slab-write-bytes! pa b1 (make-u8vector +bpb+ 22) 0 +bpb+))
                   (toks (make-u32vector (fx* 2 +tpb+) 7))
                   (kbuf (make-u8vector 64 0))
                   (hit-u32 (make-u32vector 1 0)))
              (unless (and (fx= (emmu-disk-store-derive-chain-keys! pst toks +tpb+ "m0" kbuf 0) 0)
                           (fx= (emmu-disk-store-derive-chain-keys! pst toks +tpb+ "m0" kbuf 2) 1)
                           (fx= (emmu-disk-store-put-seq-prefix! pst pseq toks (fx* 2 +tpb+) "m0") 2))
                (error "CONFORMANCE_DISK_PREFIX_CHAIN_BOUND_MISMATCH"))
              ;; Load prefix capped at `n-toks = +tpb+` (1 block) with `max-blocks = 2` when 2 blocks exist on disk
              ;; -> `(fxmin 2 1) = 1` vs mutated `(fxmax 2 1) = 2`!
              (let ((lseq (emmu-disk-store-load-prefix! pst pa 2 toks +tpb+ "m0" hit-u32)))
                (unless (and (emmu-seq? lseq)
                             (fx= (u32vector-ref hit-u32 0) 1)
                             (fx= (emmu-seq-block-count lseq) 1))
                  (when lseq (emmu-seq-release-all! lseq))
                  (error "CONFORMANCE_DISK_LOAD_PREFIX_MAX_BLOCKS_CLAMP_FAILED"
                         (u32vector-ref hit-u32 0)))
                (emmu-seq-release-all! lseq)))
            (begin
              (emmu-seq-release-all! pseq)
              (emmu-disk-store-destroy! pst)
              (emmu-arena-destroy! pa)
              (rm-rf! pdir)))))
      ;; Tight max-bytes quota probe: fits 1 entry with 0 evictions, 2nd distinct entry triggers >= 1 eviction
      (let* ((edir (string-append "/tmp/kont-disk-evict-" tag))
             (ea   (emmu-arena-create 4 +bpb+))
             (eb0  (emmu-slab-alloc! ea))
             (_    (emmu-slab-write-bytes! ea eb0 (make-u8vector +bpb+ 31) 0 +bpb+))
             (eseq (emmu-seq-assemble-from-blocks ea 1 (s32vector eb0) 1))
             (est  (emmu-disk-store-create edir (fx+ +entry-bytes+ 64) +bpb+ 1 0 +tpb+)))
        (create-directory* edir)
        (unwind-protect
          (begin
            (unless (and (fx= (emmu-disk-store-put-block-keyed! est eseq 0 (mk-key-u8 0) 0) 1)
                         (fx= (emmu-disk-store-evictions est) 0)
                         (fx= (emmu-disk-store-put-block-keyed! est eseq 0 (mk-key-u8 1) 0) 1)
                         (fx>= (emmu-disk-store-evictions est) 1)
                         (fx<= (emmu-disk-store-used-bytes est) (fx+ +entry-bytes+ 64)))
              (error "CONFORMANCE_DISK_LRU_QUOTA_EVICTION_FAILED"
                     (emmu-disk-store-evictions est)
                     (emmu-disk-store-used-bytes est))))
          (begin
            (emmu-seq-release-all! eseq)
            (emmu-disk-store-destroy! est)
            (emmu-arena-destroy! ea)
            (rm-rf! edir))))
      (unless (and (fx= (emmu-arena-bench-cow-ops 4) 4)
                   (engine-contract-admissible? EmmuKvTierDiskStoreEngine.
                     `((max-bytes . ,+max-bytes+) (bytes-per-block . ,+bpb+)))
                   (not (engine-contract-admissible? EmmuKvTierDiskStoreEngine.
                          `((max-bytes . 128) (bytes-per-block . ,+bpb+)))))
        (error "CONFORMANCE_DISK_CONTRACT_ADMISSIBILITY_FAILED"))
      (let* ((ca (emmu-arena-create 8 +bpb+))
             (r0 (emmu-seq-create ca 4)))
        (emmu-seq-append-new-block! r0)
        (let ((c1 (emmu-seq-fork r0)))
          (emmu-seq-release-all! c1))
        (emmu-seq-release-all! r0)
        (let ((leaked (emmu-arena-live-blocks ca)))
          (emmu-arena-destroy! ca)
          (unless (fx= leaked 0)
            (error "CONFORMANCE_ARENA_COW_PREFIX_LEAK" leaked))))
      (displayln "[REFUTE-PROBE] kind=fault id=tier-disk-store:inplace-corrupt-self-heal")
      (displayln "CONFORMANCE-OK steps=" n-states))))

(def (main . args)
  (when (null? args)
    (error "Usage: gxi tier-disk-store-itf-conformance.ss <itf-trace.json>"))
  (replay-trace! (car args)))
