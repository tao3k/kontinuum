;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Gerbil + Native C11 Lever-B Custody Engine (`compiler/graph-kv-bridge/c11-custody.ss`).
;;; Zero `:clan/poo` or `:gerbil-ascent` dependency so it compiles natively into
;;; Kontinuum's true-SMP `kontinuum-serve` HTTP/JSON binary (`just build-server`),
;;; driving BOTH native C11 `kont_arena_t` slab refcounts AND native C11
;;; `kont_radix_t` prefix-cache entries (`c-kont-radix-insert`/`lookup`/`release`)
;;; with reverse fact-dependency zombie-KV reclamation over `/v1/graph-kv/reconcile`.

(import :kontinuum-substrate/ffi
        (only-in :std/crypto/digest sha256))

(export (struct-out c11-custody-contract-error)
        (struct-out c11-kv-custody)
        create-c11-kv-custody
        c11-custody-register-backbone!
        c11-custody-fork-session!
        c11-custody-lookup-radix
        c11-custody-submit-gpu-ticket!
        c11-custody-retire-gpu-ticket!
        c11-custody-ingest-reconcile!
        c11-custody-stats
        c11-custody-destroy!)

;;; Distinct domain contract error so HTTP callers map ONLY explicit client contract
;;; violations to HTTP 400 while genuine internal runtime faults remain HTTP 500.
(defstruct c11-custody-contract-error
  ((message : :string))
  transparent: #t
  final: #t)

(def (raise-custody-contract! msg)
  (raise (make-c11-custody-contract-error msg)))

(def (with-lock mtx thunk)
  (dynamic-wind
    (lambda () (mutex-lock! mtx))
    thunk
    (lambda () (mutex-unlock! mtx))))

(def (extract-key-id x)
  (if (pair? x) (car x) x))

;;; Deterministic 56-bit positive prefix hash via official `:std/crypto/digest` SHA-256
;;; (guaranteed non-zero fixnum for C11 `uint64_t prefix_hash` in `kont_radix_t`).
(def (session-prefix-hash session-key tokens)
  => :fixnum
  (let* ((canon (call-with-output-string ""
                  (lambda (p) (write (cons session-key tokens) p))))
         (digest (sha256 (string->bytes canon))))
    (let lp ((i 0 :- :fixnum) (acc 0 :- :fixnum))
      => :fixnum
      (if (fx>= i 7)
        (if (fx= acc 0) 1 acc)
        (lp (fx+ i 1)
            (fx+ (fxarithmetic-shift-left acc 8)
                 (:- (u8vector-ref digest i) :fixnum)))))))

(defstruct c11-session-entry
  ((cid                    :  :fixnum)
   (session-key            :  :t)
   (prefix-hash            :  :fixnum)
   (radix-indexed?         :- :boolean)
   (slab-ids               :- :list)    ; C11 kont_arena slab IDs
   (fact-keys              :- :list)
   (logical-live?          :- :boolean)
   (invalidated-by-source? :- :boolean)
   (gpu-inflight-tickets   :- :fixnum)
   (reclaimed?             :- :boolean))
  transparent: #t
  final: #t)

(defstruct c11-kv-custody
  ((mutex                  :- :mutex)
   (arena                  :  :t)       ; foreign kont_arena_t* (C11 atomic lock-free)
   (radix                  :  :t)       ; foreign kont_radix_t* (mutex-guarded)
   (owns-arena?            :  :boolean)
   (slab-bytes             :  :fixnum)
   (tick                   :- :fixnum)
   (next-cid               :- :fixnum)
   (sessions-by-key        :~ hash-table?)
   (reverse-fact-index     :~ hash-table?) ; fact-key -> list of session-keys
   (proactive-reclaims     :- :fixnum)
   (radix-reclaims         :- :fixnum)
   (reclaimed-slabs        :- :fixnum)
   (deferred-gpu-reclaims  :- :fixnum)
   (shared-prefix-spared   :- :fixnum))
  id: tao3k/kontinuum#c11-kv-custody
  transparent: #t
  final: #t)

(def (create-c11-kv-custody (max-slabs : :fixnum)
                            (slab-bytes : :fixnum)
                            (external-arena #f))
  => c11-kv-custody
  (when (or (<= max-slabs 0) (<= slab-bytes 0))
    (error "create-c11-kv-custody: max-slabs and slab-bytes must be positive"
           max-slabs slab-bytes))
  (let* ((owns? (not external-arena))
         (arena (or external-arena (c-kont-arena-create max-slabs slab-bytes)))
         (radix (c-kont-radix-create arena max-slabs)))
    (make-c11-kv-custody
      (make-mutex 'kontinuum-c11-kv-custody)
      arena
      radix
      owns?
      slab-bytes
      0
      1
      (make-hash-table)
      (make-hash-table)
      0 0 0 0 0)))

(def (index-facts-unlocked! (m :- c11-kv-custody) session-key fact-keys)
  (for-each
    (lambda (fk)
      (let ((prev (or (hash-get m.reverse-fact-index fk) '())))
        (unless (member session-key prev)
          (hash-put! m.reverse-fact-index fk (cons session-key prev)))))
    fact-keys))

(def (alloc-n-slabs! arena n)
  (let lp ((i 0) (acc '()))
    (if (fx>= i n)
      (reverse acc)
      (let ((sid (c-kont-slab-alloc arena)))
        (when (fx< sid 0)
          (for-each (lambda (s) (c-kont-slab-release arena s)) acc)
          (error "c11-kv-custody: arena out of slabs"))
        (lp (fx+ i 1) (cons sid acc))))))

;;; Custody-gated native C11 radix + slab reclaim (`MayProactivelyReclaimSlab`):
;;;   1. Releases the session's native C11 `kont_radix_t` prefix entry (if indexed);
;;;   2. Releases each C11 slab via `c-kont-slab-release`; slabs with refcount > 1
;;;      (shared with surviving sibling/backbone sessions) stay resident in C11 arena!
(def (attempt-c11-reclaim-unlocked! (m :- c11-kv-custody) (e :- c11-session-entry))
  (cond
    (e.reclaimed? 0)
    (e.logical-live? 0)
    ((fx> e.gpu-inflight-tickets 0)
     (set! m.deferred-gpu-reclaims (fx+ m.deferred-gpu-reclaims 1))
     0)
    (else
     (when e.radix-indexed?
       (when (fx= (c-kont-radix-release m.radix e.prefix-hash) 1)
         (set! m.radix-reclaims (fx+ m.radix-reclaims 1)))
       (set! e.radix-indexed? #f))
     (let ((freed 0) (spared 0))
       (for-each
         (lambda (sid)
           (let ((rc-before (c-kont-slab-refcount m.arena sid)))
             (c-kont-slab-release m.arena sid)
             (if (fx<= rc-before 1)
               (set! freed (fx+ freed 1))
               (set! spared (fx+ spared 1)))))
         e.slab-ids)
       (set! e.reclaimed? #t)
       (set! m.proactive-reclaims (fx+ m.proactive-reclaims 1))
       (set! m.reclaimed-slabs (fx+ m.reclaimed-slabs freed))
       (set! m.shared-prefix-spared (fx+ m.shared-prefix-spared spared))
       freed))))

(def (c11-custody-register-backbone! (mgr : c11-kv-custody)
                                     session-key
                                     (tokens : :list)
                                     (fact-keys : :list := '()))
  => :fixnum
  (using (m mgr :- c11-kv-custody)
    (with-lock m.mutex
      (lambda ()
        (when (hash-get m.sessions-by-key session-key)
          (raise-custody-contract! "duplicate session key"))
        (let* ((slabs (alloc-n-slabs! m.arena (max 1 (length tokens))))
               (phash (session-prefix-hash session-key tokens))
               (_ (set! m.tick (fx+ m.tick 1)))
               (indexed? (fx= (c-kont-radix-insert m.radix phash (car slabs) m.tick) 1))
               (cid m.next-cid)
               (entry (make-c11-session-entry
                        cid session-key phash indexed? slabs fact-keys #t #f 0 #f)))
          (set! m.next-cid (fx+ cid 1))
          (hash-put! m.sessions-by-key session-key entry)
          (index-facts-unlocked! m session-key fact-keys)
          cid)))))

(def (c11-custody-fork-session! (mgr : c11-kv-custody)
                                parent-key
                                child-key
                                (extra-tokens : :list := '())
                                (extra-fact-keys : :list := '()))
  => :fixnum
  (using (m mgr :- c11-kv-custody)
    (with-lock m.mutex
      (lambda ()
        (when (hash-get m.sessions-by-key child-key)
          (raise-custody-contract! "duplicate child session key"))
        (let ((parent (hash-get m.sessions-by-key parent-key)))
          (unless parent
            (raise-custody-contract! "unknown parent session key"))
          (using (p parent :- c11-session-entry)
            (when p.reclaimed?
              (raise-custody-contract! "cannot fork reclaimed parent session"))
            (for-each (lambda (sid) (c-kont-slab-retain m.arena sid)) p.slab-ids)
            (let* ((extra (if (null? extra-tokens) '() (alloc-n-slabs! m.arena (length extra-tokens))))
                   (all-slabs (append p.slab-ids extra))
                   (anchor-slab (if (pair? extra) (car extra) (car all-slabs)))
                   (phash (session-prefix-hash child-key (cons parent-key extra-tokens)))
                   (_ (set! m.tick (fx+ m.tick 1)))
                   (indexed? (fx= (c-kont-radix-insert m.radix phash anchor-slab m.tick) 1))
                   (all-facts (append p.fact-keys extra-fact-keys))
                   (cid m.next-cid)
                   (entry (make-c11-session-entry
                            cid child-key phash indexed? all-slabs all-facts #t #f 0 #f)))
              (set! m.next-cid (fx+ cid 1))
              (hash-put! m.sessions-by-key child-key entry)
              (index-facts-unlocked! m child-key all-facts)
              cid)))))))

;;; Native C11 `kont_radix_t` hit check for a registered session (`>= 0` slab id or `-1` miss).
(def (c11-custody-lookup-radix (mgr : c11-kv-custody) session-key)
  => :fixnum
  (using (m mgr :- c11-kv-custody)
    (with-lock m.mutex
      (lambda ()
        (let ((entry (hash-get m.sessions-by-key session-key)))
          (if (not entry)
            -1
            (using (e entry :- c11-session-entry)
              (set! m.tick (fx+ m.tick 1))
              (c-kont-radix-lookup m.radix e.prefix-hash m.tick))))))))

(def (c11-custody-submit-gpu-ticket! (mgr : c11-kv-custody) session-key)
  => :fixnum
  (using (m mgr :- c11-kv-custody)
    (with-lock m.mutex
      (lambda ()
        (let ((entry (hash-get m.sessions-by-key session-key)))
          (unless entry
            (raise-custody-contract! "unknown session key"))
          (using (e entry :- c11-session-entry)
            (when e.reclaimed?
              (raise-custody-contract! "cannot pin reclaimed session"))
            (set! e.gpu-inflight-tickets (fx+ e.gpu-inflight-tickets 1))
            e.gpu-inflight-tickets))))))

(def (c11-custody-retire-gpu-ticket! (mgr : c11-kv-custody) session-key)
  => :list
  (using (m mgr :- c11-kv-custody)
    (with-lock m.mutex
      (lambda ()
        (let ((entry (hash-get m.sessions-by-key session-key)))
          (unless entry
            (raise-custody-contract! "unknown session key"))
          (using (e entry :- c11-session-entry)
            (when (fx<= e.gpu-inflight-tickets 0)
              (raise-custody-contract! "gpu ticket underflow: no in-flight ticket to retire"))
            (set! e.gpu-inflight-tickets (fx- e.gpu-inflight-tickets 1))
            (let ((freed (if (and e.invalidated-by-source?
                                  (not e.logical-live?)
                                  (fx= e.gpu-inflight-tickets 0))
                           (attempt-c11-reclaim-unlocked! m e)
                           0)))
              `((remaining-tickets . ,e.gpu-inflight-tickets)
                (reclaimed? . ,e.reclaimed?)
                (freed-slabs . ,freed)))))))))

(def (c11-custody-ingest-reconcile! (mgr : c11-kv-custody) reconcile-alist)
  => :list
  (let* ((get-l (lambda (k)
                  (let ((p (and (list? reconcile-alist) (assq k reconcile-alist))))
                    (if (and p (list? (cdr p))) (cdr p) '()))))
         (all-keys (map extract-key-id
                        (append (get-l 'invalidated-claims)
                                (get-l 'structural-drifted)
                                (get-l 'neg-expansions)
                                (get-l 'kv-rejected)))))
    (using (m mgr :- c11-kv-custody)
      (with-lock m.mutex
        (lambda ()
          (let ((affected '())
                (reclaimed '())
                (deferred '())
                (freed-total 0))
            (for-each
              (lambda (fk)
                (for-each
                  (lambda (skey)
                    (unless (member skey affected)
                      (set! affected (cons skey affected))))
                  (or (hash-get m.reverse-fact-index fk) '())))
              all-keys)
            (for-each
              (lambda (skey)
                (let ((entry (hash-get m.sessions-by-key skey)))
                  (when entry
                    (using (e entry :- c11-session-entry)
                      (set! e.invalidated-by-source? #t)
                      (set! e.logical-live? #f)
                      (if (fx> e.gpu-inflight-tickets 0)
                        (begin
                          (attempt-c11-reclaim-unlocked! m e)
                          (set! deferred (cons skey deferred)))
                        (let ((freed (attempt-c11-reclaim-unlocked! m e)))
                          (set! freed-total (+ freed-total freed))
                          (set! reclaimed (cons skey reclaimed))))))))
              (reverse affected))
            `((invalidated-sessions . ,(reverse affected))
              (reclaimed-sessions . ,(reverse reclaimed))
              (deferred-gpu-sessions . ,(reverse deferred))
              (freed-slabs . ,freed-total))))))))

(def (c11-custody-stats (mgr : c11-kv-custody))
  => :list
  (using (m mgr :- c11-kv-custody)
    (with-lock m.mutex
      (lambda ()
        `((live-c11-blocks . ,(c-kont-arena-live-blocks m.arena))
          (peak-c11-blocks . ,(c-kont-arena-peak-live-blocks m.arena))
          (radix-live-entries . ,(c-kont-radix-live-entries m.radix))
          (radix-reclaims . ,m.radix-reclaims)
          (proactive-reclaims . ,m.proactive-reclaims)
          (reclaimed-slabs . ,m.reclaimed-slabs)
          (deferred-gpu-reclaims . ,m.deferred-gpu-reclaims)
          (shared-prefix-spared . ,m.shared-prefix-spared))))))

(def (c11-custody-destroy! (mgr : c11-kv-custody))
  => :fixnum
  (using (m mgr :- c11-kv-custody)
    (with-lock m.mutex
      (lambda ()
        (hash-for-each
          (lambda (_k (e :- c11-session-entry))
            (unless e.reclaimed?
              (set! e.logical-live? #f)
              (set! e.gpu-inflight-tickets 0)
              (attempt-c11-reclaim-unlocked! m e)))
          m.sessions-by-key)
        (c-kont-radix-destroy m.radix)
        (let ((live (c-kont-arena-live-blocks m.arena)))
          (when m.owns-arena?
            (c-kont-arena-destroy m.arena))
          live)))))
