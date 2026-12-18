#!/usr/bin/env python3
"""Mechanical 11-Point Engineering Checklist Gate for Kontinuum.

Checks all 11 engineering invariants across std/, compiler/, kernel/, runtime/,
server/, models/, profiles/, reasoning/, and dev/proofs/ in a single deterministic pass.
"""

import collections
import os
import re
import sys

TOP_DIRS = (
    "std",
    "compiler",
    "kernel",
    "runtime",
    "server",
    "models",
    "profiles",
    "reasoning",
)


def strip_comments(line: str) -> str:
    in_str = False
    esc = False
    out = []
    for ch in line:
        if esc:
            out.append(ch)
            esc = False
            continue
        if ch == "\\" and in_str:
            out.append(ch)
            esc = True
            continue
        if ch == '"':
            in_str = not in_str
            out.append(ch)
            continue
        if ch == ";" and not in_str:
            break
        out.append(ch)
    return "".join(out)


def scm_token_re(names):
    return re.compile(
        r"(?<![A-Za-z0-9_!?+\-*/:<>=])("
        + "|".join(re.escape(n) for n in names)
        + r")(?![A-Za-z0-9_!?+\-*/:<>=])"
    )


def tarjan_sccs(nodes, edges):
    idx_c = [0]
    stack = []
    on_stack = set()
    indices = {}
    lowlink = {}
    sccs = []

    def sc(v):
        indices[v] = lowlink[v] = idx_c[0]
        idx_c[0] += 1
        stack.append(v)
        on_stack.add(v)
        for w in edges.get(v, ()):
            if w not in nodes:
                continue
            if w not in indices:
                sc(w)
                lowlink[v] = min(lowlink[v], lowlink[w])
            elif w in on_stack:
                lowlink[v] = min(lowlink[v], indices[w])
        if lowlink[v] == indices[v]:
            comp = []
            while True:
                w = stack.pop()
                on_stack.remove(w)
                comp.append(w)
                if w == v:
                    break
            if len(comp) > 1:
                sccs.append(comp)

    for v in sorted(nodes):
        if v not in indices:
            sc(v)
    return sccs


def main() -> int:
    rx_sleep = scm_token_re(["thread-sleep!"])
    rx_mutex = scm_token_re(
        [
            "make-mutex",
            "mutex-lock!",
            "mutex-unlock!",
            "make-condition-variable",
            "with-owned-mutex-wait",
            "condition-variable-signal!",
            "condition-variable-broadcast!",
        ]
    )
    rx_imp = re.compile(r":tao3k/kontinuum/([a-zA-Z0-9_-]+/[a-zA-Z0-9_-]+)")
    rx_rel_imp = re.compile(r'"(\.\./[^"]+\.ss)"')
    top_dir_set = set(TOP_DIRS)
    rx_legacy = re.compile(
        r"(bandwidth-bound|post-bandwidth|roofline|external-draft)", re.I
    )
    rx_smp = re.compile(r"\b(Gerbil-SMP|True-SMP|SMP)\b")
    rx_milestone = re.compile(
        r"\b(Phase\s+[0-9]+|PHASE[_-]?[0-9]+|RT-[0-9]+[a-z]?|M[0-9]{1,2}\.[0-9]|55\.01)\b"
    )
    rx_stale_mu = re.compile(r"\b(with-owned-mutex-wait|make-mutex|mutex-lock!)\b")
    rx_bare_sc = re.compile(r"\(string-contains(?:-ci)?\s")
    rx_host_path = re.compile(r'"/(Users|home|tmp|var/tmp)/')
    rx_getenv = re.compile(r"\(getenv\b")
    allowed_getenv_files = {
        "std/contracts/host-os-port-capability.ss",
    }
    rx_os_proc_spawn = re.compile(r"\((?:open-process|open-input-process|run-process|shell-command)\b")
    allowed_os_proc_files = {
        "std/contracts/host-os-port-capability.ss",
    }
    rx_ffi_import = re.compile(r":tao3k/kontinuum/csrc/ffi\b")
    allowed_ffi_adapter_files = {
        "runtime/substrate-bridge/blind-gpu-device-adapter.ss",
    }
    rx_raw_clock = re.compile(
        r"\((?:current-time|current-time-seconds|##current-time-point|real-time|cpu-time|current-second)(?=[\s\)])"
    )
    rx_raw_file_io = re.compile(
        r"\((?:call-with-input-file|call-with-output-file|open-input-file|open-output-file|open-file|"
        r"read-file-string|read-file-u8vector|read-file-lines|write-file-u8vector|"
        r"file-exists\?|file-info|file-size|file-type|delete-file|rename-file|"
        r"create-directory\*?|directory-files|copy-file)(?=[\s\)])"
    )
    rx_raw_net_io = re.compile(
        r"\((?:open-tcp-client|open-tcp-server|tcp-connect|tcp-listen|http-get|http-post)(?=[\s\)])"
    )
    rx_obsolete_sidecar = re.compile(r"(sidecar-capabilities|ffi-idwr-emmu|idwr-sidecar-cap-query!)")
    rx_raw_os_pid = re.compile(r"(:std/os/pid|\(getpid\)|##os-getpid)")
    rx_raw_os_signal = re.compile(
        r"(:std/os/signal(?:-handler)?|\(add-signal-handler!|\(remove-signal-handler!)"
    )
    rx_raw_vm_proc_count = re.compile(r"##current-vm-processor-count")
    rx_raw_system_type = re.compile(r"\(system-type(?=[\s\)])")
    rx_raw_current_dir = re.compile(r"\(current-directory(?=[\s\)])")
    rx_raw_std_os_import = re.compile(r":std/os/")
    rx_raw_command_line = re.compile(r"\(command-line(?=[\s\)])")
    rx_raw_process_exit = re.compile(r"\(exit(?=[\s\)])")
    rx_raw_cond_expand_os = re.compile(r"\(cond-expand\b[\s\S]{0,160}?\((?:darwin|linux)\b")
    rx_raw_http_server = re.compile(r"(:std/net/http/server\b|\((?:new-http-server|Server-start!|Server-stop!)(?=[\s\)]))")
    rx_raw_http_client = re.compile(r":std/net/http/client\b")
    rx_raw_os_entropy = re.compile(r":std/crypto/random\b")
    rx_raw_file_info_accessor = re.compile(r"\(file-info-(?:type|size|last-modification-time)(?=[\s\)])")
    rx_raw_misc_ports = re.compile(r":std/misc/ports\b")
    rx_raw_console_port = re.compile(r"\((?:current-error-port|current-output-port|current-input-port|console-port)(?=[\s\)])")
    rx_raw_bare_stdio = re.compile(r"\((?:displayln(?=[\s\)])|force-output\s*\)|read-line\s*\))")
    rx_raw_std_net_any = re.compile(r":std/net/[a-zA-Z0-9_/-]+")
    rx_raw_std_crypto_any = re.compile(r":std/crypto/[a-zA-Z0-9_/-]+")
    rx_raw_std_ensemble_any = re.compile(r":std/ensemble/[a-zA-Z0-9_/-]+")
    rx_raw_std_io_phys_open = re.compile(
        r"\((?:call-with-file-reader|call-with-file-writer|open-file-reader|open-file-writer|"
        r"open-file-input-port|open-file-output-port|unix-connect|unix-listen|udp-socket|udp-bind)(?=[\s\)])"
    )
    rx_raw_path_expand_norm = re.compile(r"\((?:path-expand|path-normalize)(?=[\s\)])")
    rx_raw_hardcoded_os_bin_path = re.compile(r'"(?:/usr/bin/|/bin/|/proc/|/sys/|/System/Library/)[^"]*"')
    rx_raw_vm_intrinsic = re.compile(
        r"##(?:gc|process-statistics|wait-for-io!|foreign\?|os-|device-|process-|open-|path-|file-|tty-|console-)[\w-]*"
    )
    rx_raw_env_mutation = re.compile(r"\((?:setenv|unsetenv)(?=[\s\)])")
    rx_raw_proc_handle_ops = re.compile(r"\((?:process-pid|process-status)(?=[\s\)])")
    rx_raw_file_time_mut = re.compile(r"\((?:file-last-access-and-modification-times-set!|seconds->time)(?=[\s\)])")
    rx_raw_thread_prio = re.compile(r"\(thread-base-priority-set!(?=[\s\)])")
    rx_raw_hardcoded_os_prefix_path = re.compile(
        r'"/(?:opt|usr|bin|sbin|etc|var|System|Library|proc|dev|sys)/'
    )
    allowed_io_clock_port_files = {
        "std/contracts/host-io-clock-port-capability.ss",
    }
    allowed_http_port_files = {
        "std/contracts/host-http-port-capability.ss",
    }
    allowed_console_port_files = {
        "std/contracts/host-console-port-capability.ss",
    }
    allowed_std_net_port_files = {
        "std/contracts/host-io-clock-port-capability.ss",
        "std/contracts/host-http-port-capability.ss",
    }
    allowed_std_crypto_port_files = {
        "std/contracts/host-http-port-capability.ss",
        "std/contracts/host-crypto-ensemble-port-capability.ss",
    }
    allowed_std_ensemble_port_files = {
        "std/contracts/host-crypto-ensemble-port-capability.ss",
    }
    allowed_os_bin_path_files = {
        "std/contracts/host-os-port-capability.ss",
        "std/contracts/host-io-clock-port-capability.ss",
        "std/contracts/host-device-port-capability.ss",
        "std/contracts/host-http-port-capability.ss",
        "std/contracts/host-console-port-capability.ss",
    }
    allowed_vm_intrinsic_files = {
        "std/contracts/host-os-port-capability.ss",
        "std/contracts/host-device-port-capability.ss",
        "runtime/substrate-bridge/blind-gpu-device-adapter.ss",
    }
    allowed_std_os_port_files = {
        "std/contracts/host-os-port-capability.ss",
        "std/contracts/host-io-clock-port-capability.ss",
        "std/contracts/host-device-port-capability.ss",
    }
    rx_silent_catch = re.compile(
        r"with-catch\s+\(lambda\s+\([^)]*\)\s+(#f|#t|\(void\)|'\(\)|0|-1|\"\"|'none|'error)\s*\)"
        r"|with-catch\s+\(lambda\s+\(_[^)]*\)\s+\(values\s+#f\b[^)]*\)\s*\)"
        r"|with-catch\s+(false|void)\b"
    )
    rx_probe_op = re.compile(
        r"(file-info|file-size|delete-file|close-port|close-input|close-output|create-directory|remove-file|file-exists\?|"
        r"completion-wait!|completion-post!|thread-terminate!|thread-join!|thread-send|thread-base-priority-set!|host-thread-terminate!|host-thread-join!|host-thread-send|host-transport-socket-close!|host-transport-writer-close!|host-port-close!|host-port-close-input!|host-port-close-output!|host-port-write-subu8vector!|host-transport-buffered-writer-write-string-utf8|"
        r"\bjson\b|read-json|string->json|json-object|->json|json->|"
        r"\bhex\b|hex->|->hex|"
        r"\bdecode|\bparse|\bparser\b|string->number|utf8->string|read-line|read-all|read-u8|read-file-|read-bounded-regular-sexp|"
        r"open-input|open-output|open-process|open-file-device|host-process-run-capture|host-storage-|host-transport-|host-block-device-|host-wake-pipe-|\(kill\s|"
        r"call-with-input-file|read\s+srv|import-module|"
        r"apply-span-edits/verified|fold-thought-source->holes|lex-source-with-grammar-entry|prepare-thought-region-source|"
        r"\.close!|\.shutdown!|-close!|-destroy!|-shutdown!|-stop!|-free!|-unmap!|-release!|-abort!|-cancel!|"
        r"Closer-close|Network-close|CapabilityContext-close|Stream-close|Writer-close|Connection-close|device-close|\bflock\b|"
        r"channel-close|close-channel|close-data-channel!|close-offheap-data-client!|close-offheap-data-server!|close-fn|DualSiliconBank-close-pair-fn|"
        r"disconnect-peer!|disconnect-fn|remote-moe-stats|%write-frame\+payload!|"
        r"gdn-pool-release-slot!|star-root-pool-release-all!|hybrid-router-release-cpu-lane!|model-session-reset!|"
        r"drop-continuation-resources!|drain-cold-evict-completions!|destroy-fn|quiescent-coord-close-|"
        r"send-reply!|write-sse-done!|write-sse-tool-call-deltas!|write-subu8vector|data: \[DONE\]|finish-req!|ensemble-host-cancel-reply-waiter!|"
        r"channel-try-put|channel-put\s+.*'shutdown|'stop|'shutdown|'retire|timeout:\s+0\.|"
        r"unregister|cleanup|dispose|stop-.*-actor!|\bunlink\b|\bstat\b|\blstat\b|\bchmod\b|rename-file|directory-files|"
        r"socket|\bconnect\b|\baccept\b|tcp-|udp-|http-|\bcurl\b|tls-|ssl-|"
        r"-cap-mask\b|metal-eval-is-healthy\b|host-os-telemetry-u64!|host-probe-uma-headroom!|merkle-kv-probe-peer!|BufferedWriter-write-string-utf8)"
    )
    rx_domain_digit_stem = re.compile(
        r"(super32|keg3|e2e|fp8|fp16|bf16|f16|f32|f64|i8|u8|u32|u64|q2|q4|q8|sha256|fnv64|qwen[0-9]+|gemma[0-9]+)",
        re.IGNORECASE,
    )
    rx_top_level_raw_box = re.compile(r"^\s*\(def\s+[A-Za-z0-9_?!*%/<>=+-]+\s+\(box\b")
    rx_top_level_def = re.compile(r'^\((?:def|define)\s+([^\s()\[\]{}";]+)(?=[\s()\[\]{}";]|$)')
    rx_set_bang = re.compile(r'\(set!\s+([^\s()\[\]{}";]+)(?=[\s()\[\]{}";]|$)')
    rx_top_level_ht = re.compile(r'^\(def\s+([^\s()\[\]{}";]+)\s+\(make-hash-table\b')
    rx_top_level_spinlock = re.compile(r'^\(def\s+([^\s()\[\]{}";]+)\s+\(SpinLock\b')
    rx_any_spinlock = re.compile(
        r'(?::std/sync/spinlock|\(SpinLock\b|\bwith-spin-lock\b|\bspin-(?:un)?lock!)'
    )
    rx_raw_bool_cas = re.compile(
        r'\(\s*(?:if|when|unless|not|and|or)\s+\(atomic-(?:fx)?box-compare-and-swap!'
    )
    rx_ht_sync_gate = re.compile(
        r'\b(?:with-spin-lock|with-completion-fifo-gate|call-with-completion-fifo-gate|'
        r'make-spinlock|make-completion-fifo-gate|make-actor|actor-gate)\b'
    )

    prod_files = 0
    sleep_hits = []
    mutex_hits = []
    mutex_guard_imports = 0
    top_level_raw_box_globals = []
    top_level_mutated_globals = []
    unsynchronized_top_level_hash_tables = []
    top_level_spinlock_globals = []
    kernel_profiles_spinlock_hits = []
    runtime_spinlock_hits = []
    global_spinlock_hits = []
    raw_bool_cas_bugs = []
    host_path_hits = []
    over_800 = []
    getenv_boundary = 0
    getenv_non_boundary = []
    raw_silent_catches = 0
    silent_non_probe = []
    legacy_hits = 0
    smp_hits = 0
    milestone_code_hits = 0
    milestone_comment_hits = 0
    stale_mutex_comment_hits = 0
    digit_filenames = []
    live_native_prod_filenames = []
    rx_live_native_path = re.compile(r"(^|[/_.-])(live|native)([/_.-]|$)", re.I)
    redundant_live_native_defs = []
    rx_top_def_ident = re.compile(
        r"^\s*\((?:def|defstruct|defclass|define-type|defsyntax|defrules|defrule|defproto|defconst|defgeneric|\.def)\s+\(?\s*([A-Za-z0-9_!?\-+*/.<>=:@$%^&~]+)"
    )
    rx_pascal_live_native = re.compile(
        r"(?:^[A-Z][A-Za-z0-9_.\-]*?(?:Live|Native)|^(?:Live|Native))[A-Za-z0-9_.\-]*"
    )
    rx_allowed_live_native_words = re.compile(
        r"(?:alive|deliver|alternative|nominative|imaginative|declarative|combinative|relative|liveness|livelock|u8vector-[us](?:16|32|64)-native-|native-endian|native-order)",
        re.I,
    )
    std_imports_higher = []
    compiler_imports_higher = []
    profiles_imports_higher = []
    kernel_imports_higher = []
    temporal_causality_imports_runtime = []
    evidence_imports_runtime = []
    evolution_imports_runtime = []
    lineage_imports_runtime = []
    reasoning_imports_runtime = []
    reasoning_imports_mtl_graph = []
    models_spec_imports_higher = []
    non_server_imports_server = []
    cross_pkg_rel_imports = []
    yuanxu_requires_invalid = []
    build_spec_integrity_violations = []
    build_spec_unlisted_modules = []
    build_spec_files_checked = 0
    pkg_missing_build_ss = []
    bare_string_contains = []
    raw_ffi_imports_outside_adapter = []
    raw_os_proc_spawns_outside_port = []
    raw_clock_outside_port = []
    raw_file_io_outside_port = []
    raw_net_io_outside_port = []
    obsolete_sidecar_refs = []
    raw_os_pid_outside_port = []
    raw_os_signal_outside_port = []
    raw_vm_proc_count_outside_port = []
    raw_system_type_outside_port = []
    raw_current_dir_outside_port = []
    raw_std_os_imports_outside_port = []
    raw_command_line_outside_port = []
    raw_process_exit_outside_port = []
    raw_cond_expand_os_outside_port = []
    raw_http_server_outside_port = []
    raw_http_client_outside_port = []
    raw_os_entropy_outside_port = []
    raw_file_info_accessors_outside_port = []
    raw_misc_ports_outside_port = []
    raw_console_port_outside_port = []
    raw_bare_stdio_outside_port = []
    raw_std_net_any_outside_port = []
    raw_std_crypto_any_outside_port = []
    raw_std_ensemble_any_outside_port = []
    raw_std_io_phys_open_outside_port = []
    raw_path_expand_norm_outside_port = []
    raw_hardcoded_os_bin_path_outside_port = []
    raw_vm_intrinsic_outside_port = []
    raw_env_mutation_outside_port = []
    raw_proc_handle_ops_outside_port = []
    raw_file_time_mut_outside_port = []
    raw_thread_prio_outside_port = []
    non_runtime_imports_substrate_bridge = []
    raw_hardcoded_os_prefix_path_outside_port = []
    non_substrate_imports_host_os_probe = []
    non_substrate_imports_substrate_isa_bridge = []
    non_substrate_imports_decoupled_substrate_modules = []
    non_substrate_imports_non_adapter_substrate_bridge = []
    raw_processor_id_outside_port = []
    substrate_bridge_allowlist_violations = []
    repo_excised_substrate_shim_refs = []
    raw_thread_lifecycle_outside_port = []
    raw_socket_handle_io_outside_port = []
    raw_vm_object_hash_outside_port = []
    blind_gpu_adapter_caller_violations = []
    raw_std_io_import_outside_port = []
    raw_port_lifecycle_subu8_outside_port = []
    hardcoded_cache_build_path_outside_port = []
    hardcoded_loopback_addr_outside_port = []
    hardcoded_toolchain_bin_outside_port = []
    dual_write_legacy_shadow_state = []
    serving_boundary_legacy_shackles = []
    wire_lease_clos_epoch_legacy_shackles = []
    slab_lifecycle_gossip_abduction_legacy_shackles = []
    atomic_lifecycle_cluster_timeline_legacy_shackles = []
    single_authority_emmu_inline_counter_track_shackles = []
    device_agnostic_decode_actuator_jacobi_telemetry_shackles = []
    disjoint_cascade_slab_zero_alloc_proposal_truthful_containment_shackles = []
    eager_cap_materialization_and_reply_fault_isolation_violations = []
    rx_disjoint_cascade_proposal_shackles = re.compile(
        r"(?<![A-Za-z0-9_!?<>=-])(?:"
        r"spec-cascade-propose-drafts!|"
        r"suffix-drafter-propose|"
        r"latent-propagator-propose"
        r")(?![A-Za-z0-9_!?<>=-])"
    )
    rx_device_agnostic_decode_actuator_jacobi_shackles = re.compile(
        r"(?<![A-Za-z0-9_!?<>=-])(?:"
        r"make-metal-graph-decode-backend|"
        r"make-metal-continuation-forward-fn|"
        r"jacobi-metal-driver(?:-reset!|-stats|-[A-Za-z0-9_!?<>-]+)?|"
        r"create-jacobi-metal-driver|"
        r"jacobi-metal-seed-tokens!|"
        r"jacobi-metal-observe-external-tokens!|"
        r"jacobi-metal-draft-v!|"
        r"jacobi-metal-exec-wave!|"
        r"jacobi-metal-set-quotient!|"
        r"JacobiMetalDriver\.|"
        r"holographic-moe-corouter-read-silicon-stats!"
        r")(?![A-Za-z0-9_!?<>=-])"
    )
    rx_atomic_lifecycle_cluster_timeline_shackles = re.compile(
        r"(?<![A-Za-z0-9_!?<>=-])(?:"
        r"emmu-direct-arena-closed\?-set!|"
        r"smt-direct-index-closed\?-set!|"
        r"epoch-ring-closed\?-set!|"
        r"dram-offload-seq-committed\?-set!|"
        r"dram-offload-seq-destroyed\?-set!|"
        r"cluster-state-affinity(?:-set!)?|"
        r"kont-idwr-session-timeline-v1"
        r")(?![A-Za-z0-9_!?<>=-])"
    )
    dual_lifecycle_field_pairs = (
        ("closed?", ("closed-b", "closed-box")),
        ("released?", ("released-b", "released-box")),
        ("destroyed?", ("destroyed-b", "destroyed-box")),
        ("committed?", ("committed-b", "committed-box")),
        ("stopped?", ("stopped-b", "stopped-box")),
        ("disposed?", ("disposed-b", "disposed-box")),
    )
    entropy_decode_legacy_shackles = []
    rx_entropy_decode_legacy_shackles = re.compile(
        r"(?<![A-Za-z0-9_!?<>=-])(?:"
        r"decode-backend-self-draft-fn|"
        r"self-draft-fn|"
        r"\+mode-ridge-cap\+|"
        r"\+m-topk-tree-hits\+|"
        r"topk-tree-hits|"
        r"topk_tree_hits|"
        r"adaptive-k1-waves|"
        r"adaptive_k1_waves|"
        r"adaptive-branch-waves|"
        r"adaptive_branch_waves"
        r")(?![A-Za-z0-9_!?<>=-])"
    )
    rx_dual_write_legacy_shadow = re.compile(
        r"(?<![A-Za-z0-9_!?<>=-])(?:"
        r"traffic-governance-ctrl-legacy-st|"
        r"%mirror-legacy-boxes!|"
        r"mesh-gateway-ctrl-legacy-stats-vec|"
        r"legacy-stats-vec:|"
        r"LegacySub8Schedule\.|"
        r"'legacy-sub8|"
        r"rr-cursor-box|"
        r"%gw-read-counter|"
        r"in-flight-box|max-in-flight-box|serialized-count-box|"
        r"barrier-armed-box|disconnect-aborts-box|last-disconn-sent-box|"
        r"last-healthy-box|last-sleeping-box|"
        r"policy-version-box|policy-snapshot-box|policy-version-atomic|"
        r"state-migrations-box|"
        r"sleeping-box|sleep-level-box|sleep-503-box|tenant-inflight-503-box|"
        r"responses-seq-box|responses-hits-box|responses-misses-box|responses-cross-model-box|"
        r"state-handoff-proto-box|state-exports-box|state-imports-box|state-tamper-409-box"
        r")(?![A-Za-z0-9_!?<>=-])"
    )
    rx_server_policy_box_shadow = re.compile(
        r"(?<![A-Za-z0-9_!?<>=-])policy-box(?![A-Za-z0-9_!?<>=-])"
    )
    rx_serving_boundary_legacy_shackles = re.compile(
        r"(?<![A-Za-z0-9_!?<>=-])(?:"
        r"\+RACE-CANCEL-ANY-EPOCH\+|"
        r"\*fallback-delimited-config-snap\*|"
        r"%fallback-config-snapshot|"
        r"cir-metal-cache(?:[?]|-[A-Za-z0-9_!?-]+)?|"
        r"make-cir-metal-cache|"
        r"causal-ir-metal-cache-for-runtime|"
        r"%make-fresh-metal-cache|"
        r"cir-runtime-entry-metal-cache"
        r")(?![A-Za-z0-9_!?<>=-])|"
        r"\[\s*'cancel-tree-race(?=\s)"
    )
    rx_wire_lease_clos_epoch_legacy_shackles = re.compile(
        r"(?<![A-Za-z0-9_!?<>=-])(?:"
        r"still-wire-ring-acquire-slot!|"
        r"still-wire-ring-encode-plan!|"
        r"clos-gen-cache-call!|"
        r"%dedup-candidate-triples"
        r")(?![A-Za-z0-9_!?<>=-])"
    )
    rx_slab_lifecycle_shadow_mut = re.compile(
        r"(?<![A-Za-z0-9_!?<>=-])(?:"
        r"emmu-slab-arena-closed\?-set!|"
        r"emmu-seq-released\?-set!"
        r")(?![A-Za-z0-9_!?<>=-])|"
        r"\(\s*set!\s*\(\s*(?:emmu-slab-arena-closed\?|emmu-seq-released\?)(?=\s)"
    )
    rx_abduction_bridge_legacy_tokens = re.compile(r"hsm_delta=|restore_wal=")
    rx_raw_std_io_import = re.compile(r":std/io(?=$|[\s()\[\]{}\";])")
    rx_raw_port_lifecycle_subu8 = re.compile(
        r"\((?:close-port|close-input-port|close-output-port|read-subu8vector|write-subu8vector)(?=[\s\)])"
    )
    rx_hardcoded_cache_build_path = re.compile(r'"[^"]*(?:\.cache/|\.gerbil/)[^"]*"')
    rx_hardcoded_loopback_addr = re.compile(
        r'"[^"]*(?:127\.0\.0\.1|0\.0\.0\.0)[^"]*"|"localhost"'
    )
    rx_hardcoded_toolchain_bin = re.compile(
        r'"(?:clang|clang\+\+|gcc|g\+\+|nvcc|hipcc|xcrun)"|'
        r'\(host-process-resolve-executable\s+"(?:sh|ps|clang)"\)'
    )
    rx_raw_thread_lifecycle = re.compile(
        r"\((?:make-thread|make-thread-group|current-thread|thread-start!|thread-join!|"
        r"thread-terminate!|thread-yield!|thread-state|thread-state-normally-terminated\?|"
        r"thread-state-abnormally-terminated\?|thread-send|thread-receive|"
        r"thread-base-priority-set!|spawn|spawn/name|spawn/group)(?=[\s\)])|"
        r"(?:^|[\s(\['`,])(?:make-thread|thread-start!|thread-join!|thread-yield!)(?=$|[\s)\]])"
    )
    rx_raw_socket_handle_io = re.compile(
        r"\((?:StreamSocket-reader|StreamSocket-writer|ServerSocket-accept|"
        r"ServerSocket-address|Closer-close|tcp-connect|tcp-listen|udp-open|"
        r"open-file-reader|open-file-writer)(?=[\s\)])"
    )
    rx_raw_vm_object_hash = re.compile(
        r"(?:##object->serial-number|##eq\?-hash)(?![A-Za-z0-9_?!*+/<>=-])"
    )
    allowed_blind_gpu_adapter_callers = {
        "runtime/wavefront/device-program.ss",
        "runtime/inference-engine/device-evaluator.ss",
    }
    rx_sub_host_os_probe_imp = re.compile(r":tao3k/kontinuum/runtime/substrate-bridge/host-os-probe\b")
    rx_sub_isa_bridge_imp = re.compile(r":tao3k/kontinuum/runtime/substrate-bridge/substrate-bridge\b")
    rx_sub_any_mod_imp = re.compile(
        r":tao3k/kontinuum/runtime/substrate-bridge/([A-Za-z0-9_-]+)(?=[\s()\[\]{}\";]|$)"
    )
    rx_raw_processor_id = re.compile(
        r"(?:^|[\s(\['`,])(?:current-processor|processor-id|system-version|system-version-string|system-type-string|machine-type)(?=$|[\s)\]])"
    )
    allowed_substrate_bridge_files = {
        "blind-gpu-device-adapter.ss",
        "build.ss",
        "interface.ss",
        "objects.ss",
        "types.ss",
    }
    excised_substrate_modules = {
        "dispatch-residency-governor",
        "emmu-slab-arena",
        "emmu-slab-storage",
        "execution-residency-governor",
        "execution-residency-platforms",
        "host-os-probe",
        "hybrid-compute-offload-router",
        "memory-floor-governor",
        "memory-floor-reclaim",
        "moe-exfold-tripath",
        "platform-catalog",
        "profile-bundle",
        "residency-headroom",
        "shm-slab-engine",
        "simd-kernels",
        "slice-residency-governor",
        "sparse-expert-residency",
        "substrate-bridge",
    }
    rx_sub_decoupled_14_imp = re.compile(
        r":tao3k/kontinuum/runtime/substrate-bridge/(?:"
        r"host-os-probe|substrate-bridge|execution-residency-platforms|"
        r"platform-catalog|profile-bundle|residency-headroom|"
        r"memory-floor-reclaim|memory-floor-governor|"
        r"dispatch-residency-governor|slice-residency-governor|"
        r"hybrid-compute-offload-router|moe-exfold-tripath|"
        r"sparse-expert-residency|execution-residency-governor"
        r")(?=[\s()\[\]{}\";]|$)"
    )
    edges = collections.defaultdict(set)
    pkgs = set()
    owner_feats = collections.defaultdict(set)
    for d in TOP_DIRS:
        if not os.path.isdir(d):
            continue
        for pkg_name in os.listdir(d):
            fdir = os.path.join(d, pkg_name, "features")
            if os.path.isdir(fdir):
                for feat_name in os.listdir(fdir):
                    if os.path.isdir(os.path.join(fdir, feat_name)):
                        owner_feats[pkg_name].add(feat_name)
    rx_yuanxu_req = re.compile(r"requires:\s*'\(([^)]*)\)")

    def record_tier_edge(src_top, path, lineno, tgt_top, tgt):
        if src_top == "std" and tgt_top != "std":
            std_imports_higher.append((path, lineno, tgt))
        if src_top == "compiler" and tgt_top not in ("std", "compiler"):
            compiler_imports_higher.append((path, lineno, tgt))
        if src_top == "profiles" and tgt_top in ("models", "runtime", "reasoning", "server"):
            profiles_imports_higher.append((path, lineno, tgt))
        if src_top == "kernel" and tgt_top in ("runtime", "models", "reasoning", "server"):
            kernel_imports_higher.append((path, lineno, tgt))
        if path.startswith("reasoning/temporal-causality/") and tgt_top in ("runtime", "server"):
            temporal_causality_imports_runtime.append((path, lineno, tgt))
        if path.startswith("reasoning/evidence/") and tgt_top in ("runtime", "server"):
            evidence_imports_runtime.append((path, lineno, tgt))
        if path.startswith("reasoning/evolution/") and tgt_top in ("runtime", "server"):
            evolution_imports_runtime.append((path, lineno, tgt))
        if path.startswith("reasoning/lineage/") and tgt_top in ("runtime", "server"):
            lineage_imports_runtime.append((path, lineno, tgt))
        if src_top == "reasoning" and tgt_top in ("runtime", "server"):
            reasoning_imports_runtime.append((path, lineno, tgt))
        if src_top == "reasoning" and tgt == "models/mtl-graph":
            reasoning_imports_mtl_graph.append((path, lineno, tgt))
        if (
            src_top == "models"
            and not path.startswith("models/mtl-graph/")
            and (tgt_top in ("runtime", "reasoning", "server") or tgt == "models/mtl-graph")
        ):
            models_spec_imports_higher.append((path, lineno, tgt))
        if src_top != "server" and tgt_top == "server":
            non_server_imports_server.append((path, lineno, tgt))
        if src_top != "runtime" and tgt == "runtime/substrate-bridge":
            non_runtime_imports_substrate_bridge.append((path, lineno, tgt))

    for d in TOP_DIRS:
        if not os.path.isdir(d):
            continue
        for pkg_name in sorted(os.listdir(d)):
            pkg_dir = os.path.join(d, pkg_name)
            if not os.path.isdir(pkg_dir):
                continue
            has_prod_ss = any(
                f.endswith(".ss") and f != "build.ss"
                for _, _, fs in os.walk(pkg_dir)
                for f in fs
            )
            if has_prod_ss and not os.path.isfile(os.path.join(pkg_dir, "build.ss")):
                pkg_missing_build_ss.append(f"{d}/{pkg_name}")
        for root, _, files in os.walk(d):
            for f in sorted(files):
                if not f.endswith(".ss"):
                    continue
                prod_files += 1
                p = os.path.join(root, f)
                if re.search(r"[0-9]", rx_domain_digit_stem.sub("", f)) and f != "build.ss":
                    digit_filenames.append(p)
                if rx_live_native_path.search(p):
                    live_native_prod_filenames.append(p)
                pkg = "/".join(p.split("/")[:2]) if p.count("/") >= 2 else p
                if p.count("/") >= 2:
                    pkgs.add(pkg)
                with open(p, encoding="utf-8", errors="replace") as fh:
                    lines = fh.readlines()
                if f == "interface.ss":
                    full_txt = "".join(lines)
                    for rm in rx_yuanxu_req.finditer(full_txt):
                        for item in rm.group(1).split():
                            if "/" not in item:
                                yuanxu_requires_invalid.append((p, item, "missing-owner"))
                            else:
                                own, fn = item.split("/", 1)
                                if fn not in owner_feats.get(own, ()):
                                    yuanxu_requires_invalid.append((p, item, "unknown-feature"))
                if len(lines) > 800:
                    over_800.append((p, len(lines)))
                if f != "build.ss" and p not in allowed_std_os_port_files and p not in allowed_ffi_adapter_files:
                    stripped_file = "\n".join(strip_comments(ln) for ln in lines)
                    if rx_raw_cond_expand_os.search(stripped_file):
                        raw_cond_expand_os_outside_port.append(p)
                top_defs = set()
                seen_mutated = set()
                top_hts = []
                file_has_sync_gate = False
                for idx0, raw in enumerate(lines, 1):
                    code0 = strip_comments(raw)
                    m_def = rx_top_level_def.match(code0)
                    if m_def and not m_def.group(1).startswith("("):
                        top_defs.add(m_def.group(1))
                    m_ht = rx_top_level_ht.match(code0)
                    if m_ht:
                        top_hts.append((idx0, m_ht.group(1)))
                    if not file_has_sync_gate and rx_ht_sync_gate.search(code0):
                        file_has_sync_gate = True
                code_joined = "\n".join(strip_comments(x) for x in lines)
                if "(defstruct " in code_joined:
                    ds_i = 0
                    while True:
                        ds_idx = code_joined.find("(defstruct ", ds_i)
                        if ds_idx < 0:
                            break
                        ds_depth = 0
                        ds_j = ds_idx
                        while ds_j < len(code_joined):
                            if code_joined[ds_j] == "(":
                                ds_depth += 1
                            elif code_joined[ds_j] == ")":
                                ds_depth -= 1
                                if ds_depth == 0:
                                    break
                            ds_j += 1
                        ds_form = code_joined[ds_idx : ds_j + 1]
                        ds_name_m = re.match(r"\(defstruct\s+([A-Za-z0-9_?!-]+)", ds_form)
                        ds_name = ds_name_m.group(1) if ds_name_m else "unknown"
                        for sh_tok, at_toks in dual_lifecycle_field_pairs:
                            if re.search(
                                r"(?<![A-Za-z0-9_?!-])" + re.escape(sh_tok) + r"(?![A-Za-z0-9_?!-])",
                                ds_form,
                            ):
                                for at_tok in at_toks:
                                    if re.search(
                                        r"(?<![A-Za-z0-9_?!-])" + re.escape(at_tok) + r"(?![A-Za-z0-9_?!-])",
                                        ds_form,
                                    ):
                                        atomic_lifecycle_cluster_timeline_legacy_shackles.append(
                                            (p, f"dual-lifecycle-struct:{ds_name}:{sh_tok}+{at_tok}")
                                        )
                        ds_i = ds_j + 1
                if "compare-and-swap!" in code_joined:
                    for m_cas in rx_raw_bool_cas.finditer(code_joined):
                        cas_ln = code_joined.count("\n", 0, m_cas.start()) + 1
                        raw_bool_cas_bugs.append((p, cas_ln))
                if top_hts and not file_has_sync_gate:
                    for ht_ln, ht_nm in top_hts:
                        if re.search(
                            r'\bhash-(?:put!|remove!|clear!)\s+'
                            + re.escape(ht_nm)
                            + r'(?=[\s()\[\]{}";]|$)',
                            code_joined,
                        ):
                            unsynchronized_top_level_hash_tables.append((p, ht_ln, ht_nm))
                for idx, raw in enumerate(lines, 1):
                    code = strip_comments(raw)
                    if top_defs and "(set!" in code:
                        for m_set in rx_set_bang.finditer(code):
                            nm = m_set.group(1)
                            if nm in top_defs and nm not in seen_mutated:
                                seen_mutated.add(nm)
                                top_level_mutated_globals.append((p, idx, nm))
                    if rx_sleep.search(code):
                        sleep_hits.append((p, idx))
                    if rx_mutex.search(code):
                        mutex_hits.append((p, idx))
                    if ":std/sync/mutex-guard" in code:
                        mutex_guard_imports += 1
                    if rx_top_level_raw_box.match(code):
                        top_level_raw_box_globals.append((p, idx))
                    m_sl = rx_top_level_spinlock.match(code)
                    if m_sl:
                        top_level_spinlock_globals.append((p, idx, m_sl.group(1)))
                    if rx_any_spinlock.search(code):
                        global_spinlock_hits.append((p, idx))
                        if p.startswith(("kernel/", "profiles/", "std/contracts/", "std/protocols/")):
                            kernel_profiles_spinlock_hits.append((p, idx))
                        if p.startswith(("compiler/", "models/", "runtime/", "reasoning/", "server/")):
                            runtime_spinlock_hits.append((p, idx))
                    if rx_host_path.search(code):
                        host_path_hits.append((p, idx))
                    if rx_bare_sc.search(code):
                        bare_string_contains.append((p, idx))
                    if rx_getenv.search(code):
                        if p in allowed_getenv_files:
                            getenv_boundary += 1
                        else:
                            getenv_non_boundary.append((p, idx))
                    if rx_ffi_import.search(code) and p not in allowed_ffi_adapter_files:
                        raw_ffi_imports_outside_adapter.append((p, idx))
                    if rx_os_proc_spawn.search(code) and p not in allowed_os_proc_files:
                        raw_os_proc_spawns_outside_port.append((p, idx))
                    if p not in allowed_os_proc_files:
                        if rx_raw_os_pid.search(code):
                            raw_os_pid_outside_port.append((p, idx))
                        if rx_raw_os_signal.search(code):
                            raw_os_signal_outside_port.append((p, idx))
                        if rx_raw_vm_proc_count.search(code):
                            raw_vm_proc_count_outside_port.append((p, idx))
                        if rx_raw_system_type.search(code):
                            raw_system_type_outside_port.append((p, idx))
                        if rx_raw_current_dir.search(code):
                            raw_current_dir_outside_port.append((p, idx))
                        if rx_raw_command_line.search(code):
                            raw_command_line_outside_port.append((p, idx))
                        if rx_raw_process_exit.search(code):
                            raw_process_exit_outside_port.append((p, idx))
                    if p not in allowed_std_os_port_files:
                        if rx_raw_std_os_import.search(code):
                            raw_std_os_imports_outside_port.append((p, idx))
                    if p not in allowed_io_clock_port_files:
                        if rx_raw_clock.search(code):
                            raw_clock_outside_port.append((p, idx))
                        if rx_raw_file_io.search(code) and not re.search(r"\(file-size\s*:", code):
                            raw_file_io_outside_port.append((p, idx))
                        if rx_raw_net_io.search(code):
                            raw_net_io_outside_port.append((p, idx))
                        if rx_raw_http_client.search(code):
                            raw_http_client_outside_port.append((p, idx))
                        if rx_raw_file_info_accessor.search(code):
                            raw_file_info_accessors_outside_port.append((p, idx))
                        if rx_raw_misc_ports.search(code):
                            raw_misc_ports_outside_port.append((p, idx))
                        if f != "build.ss" and rx_raw_path_expand_norm.search(code):
                            raw_path_expand_norm_outside_port.append((p, idx))
                        if rx_raw_std_io_phys_open.search(code):
                            raw_std_io_phys_open_outside_port.append((p, idx))
                        if rx_raw_file_time_mut.search(code):
                            raw_file_time_mut_outside_port.append((p, idx))
                    if p not in allowed_os_proc_files:
                        if rx_raw_env_mutation.search(code):
                            raw_env_mutation_outside_port.append((p, idx))
                        if rx_raw_proc_handle_ops.search(code):
                            raw_proc_handle_ops_outside_port.append((p, idx))
                        if rx_raw_thread_prio.search(code):
                            raw_thread_prio_outside_port.append((p, idx))
                    if p not in allowed_http_port_files:
                        if rx_raw_http_server.search(code):
                            raw_http_server_outside_port.append((p, idx))
                        if rx_raw_os_entropy.search(code):
                            raw_os_entropy_outside_port.append((p, idx))
                    if p not in allowed_console_port_files:
                        if rx_raw_console_port.search(code):
                            raw_console_port_outside_port.append((p, idx))
                        if rx_raw_bare_stdio.search(code):
                            raw_bare_stdio_outside_port.append((p, idx))
                    if p not in allowed_std_net_port_files:
                        if rx_raw_std_net_any.search(code):
                            raw_std_net_any_outside_port.append((p, idx))
                    if p not in allowed_std_crypto_port_files:
                        if rx_raw_std_crypto_any.search(code):
                            raw_std_crypto_any_outside_port.append((p, idx))
                    if p not in allowed_std_ensemble_port_files:
                        if rx_raw_std_ensemble_any.search(code):
                            raw_std_ensemble_any_outside_port.append((p, idx))
                    if p not in allowed_os_bin_path_files:
                        if rx_raw_hardcoded_os_bin_path.search(code):
                            raw_hardcoded_os_bin_path_outside_port.append((p, idx))
                        if rx_raw_hardcoded_os_prefix_path.search(code):
                            raw_hardcoded_os_prefix_path_outside_port.append((p, idx))
                    if p not in allowed_vm_intrinsic_files:
                        if rx_raw_vm_intrinsic.search(code):
                            raw_vm_intrinsic_outside_port.append((p, idx))
                    if not p.startswith("std/contracts/"):
                        if rx_raw_processor_id.search(code):
                            raw_processor_id_outside_port.append((p, idx))
                        if rx_raw_thread_lifecycle.search(code):
                            raw_thread_lifecycle_outside_port.append((p, idx))
                        if rx_raw_socket_handle_io.search(code):
                            raw_socket_handle_io_outside_port.append((p, idx))
                        if rx_raw_vm_object_hash.search(code):
                            raw_vm_object_hash_outside_port.append((p, idx))
                        if rx_raw_std_io_import.search(code):
                            raw_std_io_import_outside_port.append((p, idx))
                        if rx_raw_port_lifecycle_subu8.search(code):
                            raw_port_lifecycle_subu8_outside_port.append((p, idx))
                        if rx_hardcoded_cache_build_path.search(code):
                            hardcoded_cache_build_path_outside_port.append((p, idx))
                        if rx_hardcoded_loopback_addr.search(code):
                            hardcoded_loopback_addr_outside_port.append((p, idx))
                        if rx_hardcoded_toolchain_bin.search(code):
                            hardcoded_toolchain_bin_outside_port.append((p, idx))
                    if rx_dual_write_legacy_shadow.search(code) or (
                        p.startswith("server/") and rx_server_policy_box_shadow.search(code)
                    ):
                        dual_write_legacy_shadow_state.append((p, idx))
                    if rx_serving_boundary_legacy_shackles.search(code):
                        serving_boundary_legacy_shackles.append((p, idx))
                    if rx_wire_lease_clos_epoch_legacy_shackles.search(code):
                        wire_lease_clos_epoch_legacy_shackles.append((p, idx))
                    if rx_slab_lifecycle_shadow_mut.search(code):
                        slab_lifecycle_gossip_abduction_legacy_shackles.append((p, idx))
                    if p == "runtime/epistemic-collapse/epistemic-trace-jit.ss" and "(if (fx= w 0) 6 w)" in code:
                        slab_lifecycle_gossip_abduction_legacy_shackles.append((p, idx))
                    if p == "server/http-plane/causal-abduction-bridge.ss" and rx_abduction_bridge_legacy_tokens.search(code):
                        slab_lifecycle_gossip_abduction_legacy_shackles.append((p, idx))
                    if rx_atomic_lifecycle_cluster_timeline_shackles.search(code):
                        atomic_lifecycle_cluster_timeline_legacy_shackles.append((p, idx))
                    if p == "server/actor-protocol/cluster-placement.ss" and re.search(
                        r"\(\s*affinity\s*:\s*:t\s*\)", code
                    ):
                        atomic_lifecycle_cluster_timeline_legacy_shackles.append((p, idx))
                    if p == "runtime/emmu-kv/short-circuit-mmu.ss" and "(state :=" in code:
                        single_authority_emmu_inline_counter_track_shackles.append((p, idx))
                    if p in (
                        "runtime/emmu-kv/features/short-circuit-serving/engine.ss",
                        "runtime/residency/features/epistemic-serving-bridge/bridge.ss",
                    ) and "(.@ emmu state)" in code:
                        single_authority_emmu_inline_counter_track_shackles.append((p, idx))
                    if p == "runtime/emmu-kv/offheap-tcp-server.ss" and (
                        re.search(r"\(\s*recv-slabs\s*:\s*:t\s*\)", code)
                        or re.search(r"(?<![A-Za-z0-9_!?<>=-])(?:make-atomic-fxbox|atomic-fxbox-fetch-add!|atomic-fxbox-ref)(?![A-Za-z0-9_!?<>=-])", code)
                    ):
                        single_authority_emmu_inline_counter_track_shackles.append((p, idx))
                    if p in (
                        "runtime/wavefront/graph-dispatch-spec.ss",
                        "runtime/wavefront/oopp-wave-planner.ss",
                    ) and (
                        "'auto" in code
                        or "(not (eq? (current-oopp-verify-track) +six-law-track-flat-strict-zero-ulp+))" in code
                    ):
                        single_authority_emmu_inline_counter_track_shackles.append((p, idx))
                    if rx_device_agnostic_decode_actuator_jacobi_shackles.search(code):
                        device_agnostic_decode_actuator_jacobi_telemetry_shackles.append((p, idx))
                    if p == "runtime/epistemic-collapse/engine.ss" and (
                        "device-wave-actuator" in code
                        or "graph-pipeline-objects" in code
                        or "(with-catch void (lambda () (.call act" in code
                        or "(with-catch (lambda (_e) #f) (lambda () (.call act" in code
                    ):
                        device_agnostic_decode_actuator_jacobi_telemetry_shackles.append((p, idx))
                    if p == "runtime/epistemic-collapse/features/jacobi-lookahead/objects.ss" and re.search(
                        r"\(\s*(?:jacobi-metal-driver|create-metal-driver|metal-seed-tokens!|metal-observe-external!|metal-draft-v!|metal-exec-wave!|metal-driver-stats)\s*:=",
                        code,
                    ):
                        device_agnostic_decode_actuator_jacobi_telemetry_shackles.append((p, idx))
                    if p == "runtime/wavefront/holographic-moe-corouter.ss" and "read-silicon-stats!:" in code:
                        device_agnostic_decode_actuator_jacobi_telemetry_shackles.append((p, idx))
                    if rx_disjoint_cascade_proposal_shackles.search(code):
                        disjoint_cascade_slab_zero_alloc_proposal_truthful_containment_shackles.append((p, idx))
                    if p in (
                        "std/algorithms/suffix-automaton.ss",
                        "std/algorithms/latent-micro-propagator.ss",
                    ) and re.search(r"(?<![A-Za-z0-9_!?<>=-])propose:", code):
                        disjoint_cascade_slab_zero_alloc_proposal_truthful_containment_shackles.append((p, idx))
                    if p in (
                        "std/algorithms/features/suffix-automaton/objects.ss",
                        "std/algorithms/features/latent-micro-propagator/objects.ss",
                    ) and "(propose :=" in code:
                        disjoint_cascade_slab_zero_alloc_proposal_truthful_containment_shackles.append((p, idx))
                    if p == "reasoning/evolution/federation-meta-governance.ss" and "(try (%host-disconnect-peer!" in code:
                        disjoint_cascade_slab_zero_alloc_proposal_truthful_containment_shackles.append((p, idx))
                    if rx_entropy_decode_legacy_shackles.search(code):
                        entropy_decode_legacy_shackles.append((p, idx))
                    if not p.startswith("runtime/substrate-bridge/"):
                        if rx_sub_host_os_probe_imp.search(code):
                            non_substrate_imports_host_os_probe.append((p, idx))
                        if rx_sub_isa_bridge_imp.search(code):
                            non_substrate_imports_substrate_isa_bridge.append((p, idx))
                        if rx_sub_decoupled_14_imp.search(code):
                            non_substrate_imports_decoupled_substrate_modules.append((p, idx))
                        for sb_m in rx_sub_any_mod_imp.finditer(code):
                            if sb_m.group(1) != "blind-gpu-device-adapter":
                                non_substrate_imports_non_adapter_substrate_bridge.append((p, idx, sb_m.group(1)))
                            elif p not in allowed_blind_gpu_adapter_callers:
                                blind_gpu_adapter_caller_violations.append((p, idx))
                    if rx_obsolete_sidecar.search(raw):
                        obsolete_sidecar_refs.append((p, idx))
                    m_tdef = rx_top_def_ident.match(code)
                    if m_tdef:
                        tdef_sym = m_tdef.group(1)
                        if not rx_allowed_live_native_words.search(tdef_sym):
                            if "native" in tdef_sym.lower() or rx_pascal_live_native.search(tdef_sym):
                                redundant_live_native_defs.append((p, idx, tdef_sym))
                    if "with-catch" in code:
                        pair = " ".join(
                            strip_comments(x).strip()
                            for x in lines[idx - 1 : min(len(lines), idx + 1)]
                        )
                        if rx_silent_catch.search(code) or rx_silent_catch.search(pair):
                            raw_silent_catches += 1
                            win = " ".join(
                                strip_comments(x).strip()
                                for x in lines[idx - 1 : min(len(lines), idx + 7)]
                            )
                            if not rx_probe_op.search(win):
                                silent_non_probe.append((p, idx))
                    if rx_legacy.search(raw):
                        legacy_hits += 1
                    if rx_smp.search(raw):
                        smp_hits += 1
                    if rx_milestone.search(code):
                        milestone_code_hits += 1
                    elif rx_milestone.search(raw):
                        milestone_comment_hits += 1
                    if len(code) < len(raw):
                        cmt = raw[len(code):]
                        if rx_stale_mu.search(cmt) and not re.search(
                            r"(ZERO|Zero|zero|no |without )", cmt
                        ):
                            stale_mutex_comment_hits += 1
                    for m in rx_imp.finditer(code):
                        tgt = m.group(1)
                        tgt_top = tgt.split("/")[0]
                        record_tier_edge(d, p, idx, tgt_top, tgt)
                        if p.count("/") >= 2 and tgt != pkg:
                            edges[pkg].add(tgt)
                    for m in rx_rel_imp.finditer(code):
                        norm = os.path.normpath(os.path.join(root, m.group(1)))
                        parts = norm.split(os.sep)
                        if len(parts) >= 2 and parts[0] in top_dir_set:
                            tgt = f"{parts[0]}/{parts[1]}"
                            record_tier_edge(d, p, idx, parts[0], tgt)
                            if p.count("/") >= 2 and tgt != pkg:
                                edges[pkg].add(tgt)
                                cross_pkg_rel_imports.append((p, idx, m.group(1)))

    sccs = tarjan_sccs(pkgs, edges)

    # Declarative Yuanxu `build.ss` `spec:` integrity & topological order hard gate
    def extract_import_blocks_text(src_txt):
        clean = "\n".join(strip_comments(ln) for ln in src_txt.splitlines())
        blocks = []
        i, n = 0, len(clean)
        while i < n:
            idx = clean.find("(import", i)
            if idx == -1:
                break
            if idx + 7 < n and not (clean[idx + 7].isspace() or clean[idx + 7] == "("):
                i = idx + 7
                continue
            depth, in_str, esc, j = 0, False, False, idx
            while j < n:
                ch = clean[j]
                if esc:
                    esc = False
                elif ch == "\\" and in_str:
                    esc = True
                elif ch == '"':
                    in_str = not in_str
                elif not in_str:
                    if ch == "(":
                        depth += 1
                    elif ch == ")":
                        depth -= 1
                        if depth == 0:
                            blocks.append(clean[idx : j + 1])
                            j += 1
                            break
                j += 1
            i = j
        return "\n".join(blocks)

    def extract_spec_entries(bs_txt):
        m = re.search(r"spec:\s*['`]\(", bs_txt)
        if not m:
            return None
        start = m.end() - 1
        depth, in_str, esc, close_p = 0, False, False, -1
        for j in range(start, len(bs_txt)):
            ch = bs_txt[j]
            if esc:
                esc = False
            elif ch == "\\" and in_str:
                esc = True
            elif ch == '"':
                in_str = not in_str
            elif not in_str:
                if ch == "(":
                    depth += 1
                elif ch == ")":
                    depth -= 1
                    if depth == 0:
                        close_p = j
                        break
        if close_p == -1:
            return None
        inner = bs_txt[start + 1 : close_p]
        entries = []
        i, n = 0, len(inner)
        while i < n:
            ch = inner[i]
            if ch.isspace():
                i += 1
            elif ch == ";":
                nl = inner.find("\n", i)
                i = n if nl == -1 else nl + 1
            elif ch == '"':
                j = i + 1
                esc2 = False
                while j < n:
                    c = inner[j]
                    if esc2:
                        esc2 = False
                    elif c == "\\":
                        esc2 = True
                    elif c == '"':
                        break
                    j += 1
                entries.append(inner[i + 1 : j])
                i = j + 1
            elif ch == "(":
                d2, in_s2, esc2, j = 0, False, False, i
                while j < n:
                    c = inner[j]
                    if esc2:
                        esc2 = False
                    elif c == "\\" and in_s2:
                        esc2 = True
                    elif c == '"':
                        in_s2 = not in_s2
                    elif not in_s2:
                        if c == "(":
                            d2 += 1
                        elif c == ")":
                            d2 -= 1
                            if d2 == 0:
                                j += 1
                                break
                    j += 1
                form = inner[i:j]
                fm = re.match(r'\(\s*(?:exe:|gxc:|ssi:|gsc:)\s*"([^"]+)"', form)
                if fm:
                    entries.append(fm.group(1))
                i = j
            else:
                i += 1
        return entries

    rx_rel_mod = re.compile(r"(?<=[\s\(])(\.\.?/[A-Za-z0-9_/\-]+)(?=[\s\)])")
    rx_quoted_mod = re.compile(r'"([A-Za-z0-9_/\.\-]+)(?:\.ss)?"')

    for d in TOP_DIRS:
        if not os.path.isdir(d):
            continue
        for root, _, files in os.walk(d):
            if "build.ss" not in files:
                continue
            bs_path = os.path.join(root, "build.ss")
            with open(bs_path, encoding="utf-8", errors="replace") as fh:
                bs_txt = fh.read()
            entries = extract_spec_entries(bs_txt)
            if entries is None:
                continue
            build_spec_files_checked += 1
            seen_entries = set()
            for e in entries:
                if e in seen_entries:
                    build_spec_integrity_violations.append((bs_path, e, "duplicate"))
                seen_entries.add(e)
                if not os.path.isfile(os.path.join(root, f"{e}.ss")):
                    build_spec_integrity_violations.append((bs_path, e, "missing-file"))
            # Bijective disk completeness: every `.ss` module inside this package (excluding sub-packages) MUST be in `spec:`
            sub_pkg_dirs = set()
            for sub_r, _, sub_fs in os.walk(root):
                if sub_r != root and "build.ss" in sub_fs:
                    sub_pkg_dirs.add(sub_r)
            for sub_r, _, sub_fs in os.walk(root):
                if any(sub_r == sp or sub_r.startswith(sp + os.sep) for sp in sub_pkg_dirs):
                    continue
                for sf in sorted(sub_fs):
                    if not sf.endswith(".ss") or sf == "build.ss":
                        continue
                    rel_mod = os.path.relpath(os.path.join(sub_r, sf), root)[:-3]
                    if rel_mod not in seen_entries:
                        build_spec_unlisted_modules.append((bs_path, rel_mod))
            pos_map = {e: idx for idx, e in enumerate(entries)}
            pkg_prefix = f":tao3k/kontinuum/{root}/"
            rx_abs_mod = re.compile(re.escape(pkg_prefix) + r"([A-Za-z0-9_/\-]+)")
            for idx, e in enumerate(entries):
                ep = os.path.join(root, f"{e}.ss")
                if not os.path.isfile(ep):
                    continue
                with open(ep, encoding="utf-8", errors="replace") as fh:
                    imp_txt = extract_import_blocks_text(fh.read())
                rel_dir = os.path.dirname(e)
                deps = set()
                for m in rx_abs_mod.finditer(imp_txt):
                    dep = m.group(1)
                    if dep in pos_map and dep != e:
                        deps.add(dep)
                for m in rx_rel_mod.finditer(imp_txt):
                    raw = m.group(1)
                    if raw.endswith(".ss"):
                        raw = raw[:-3]
                    cand = os.path.normpath(os.path.join(rel_dir, raw)) if rel_dir else os.path.normpath(raw)
                    if cand in pos_map and cand != e:
                        deps.add(cand)
                for m in rx_quoted_mod.finditer(imp_txt):
                    raw = m.group(1)
                    cand = os.path.normpath(os.path.join(rel_dir, raw)) if rel_dir else os.path.normpath(raw)
                    if cand in pos_map and cand != e:
                        deps.add(cand)
                for dep in sorted(deps):
                    if pos_map[dep] >= idx:
                        build_spec_integrity_violations.append((bs_path, e, f"topo-inversion:{dep}"))

    # Lean 4 real sorry & < 800 LOC modularity check
    lean_files = 0
    lean_theorems = 0
    lean_sorry = 0
    lean_over_800 = []
    if os.path.isdir("dev/proofs/lean"):
        for root, _, files in os.walk("dev/proofs/lean"):
            for f in sorted(files):
                if not f.endswith(".lean"):
                    continue
                lean_files += 1
                lp = os.path.join(root, f)
                with open(lp, encoding="utf-8", errors="replace") as fh:
                    txt = fh.read()
                line_cnt = len(txt.splitlines())
                if line_cnt > 800:
                    lean_over_800.append((lp, line_cnt))
                lean_theorems += len(
                    re.findall(r"^\s*(theorem|lemma)\s+", txt, flags=re.M)
                )
                no_blk = re.sub(r"/-.*?-/", "", txt, flags=re.S)
                for line in no_blk.splitlines():
                    if re.search(r"\bsorry\b", line.split("--")[0]):
                        lean_sorry += 1

    # Quint, CBMC, and proof-harness <= 800 LOC modularity check
    quint_files = 0
    quint_over_800 = []
    proof_aux_over_800 = []
    if os.path.isdir("dev/proofs"):
        for root, _, files in os.walk("dev/proofs"):
            for f in sorted(files):
                pp = os.path.join(root, f)
                if f.endswith(".qnt"):
                    quint_files += 1
                    with open(pp, encoding="utf-8", errors="replace") as fh:
                        cnt = len(fh.read().splitlines())
                    if cnt > 800:
                        quint_over_800.append((pp, cnt))
                elif f.endswith((".c", ".h", ".py")):
                    with open(pp, encoding="utf-8", errors="replace") as fh:
                        cnt = len(fh.read().splitlines())
                    if cnt > 800:
                        proof_aux_over_800.append((pp, cnt))

    print(f"PROD_SS_FILES={prod_files}")
    print(f"[1]  THREAD_SLEEP_HITS={len(sleep_hits)}")
    print(
        f"[2]  LEAN_FILES={lean_files} THEOREMS={lean_theorems} REAL_SORRY={lean_sorry} "
        f"LEAN_OVER_800_LOC={len(lean_over_800)} QUINT_FILES={quint_files} "
        f"QUINT_OVER_800_LOC={len(quint_over_800)} PROOF_AUX_OVER_800_LOC={len(proof_aux_over_800)}"
    )
    sb_dir = "runtime/substrate-bridge"
    if os.path.isdir(sb_dir):
        for entry in sorted(os.listdir(sb_dir)):
            if entry not in allowed_substrate_bridge_files:
                substrate_bridge_allowlist_violations.append(os.path.join(sb_dir, entry))

    for scan_dir in ("std", "profiles", "compiler", "kernel", "models", "reasoning", "runtime", "server", "t", "benchmarks", "dev"):
        if not os.path.isdir(scan_dir):
            continue
        for root_d, _dirs, files in os.walk(scan_dir):
            for fn in files:
                if not fn.endswith(".ss"):
                    continue
                fp = os.path.join(root_d, fn)
                with open(fp, "r", encoding="utf-8", errors="ignore") as f_scan:
                    for ln_i, ln_raw in enumerate(f_scan, 1):
                        ln_code = strip_comments(ln_raw)
                        for sb_m in rx_sub_any_mod_imp.finditer(ln_code):
                            if sb_m.group(1) in excised_substrate_modules:
                                repo_excised_substrate_shim_refs.append((fp, ln_i, sb_m.group(1)))

    print(f"[3]  HARDCODED_HOST_PATHS={len(host_path_hits)}")
    print(f"[4]  GETENV_BOUNDARY={getenv_boundary} GETENV_NON_BOUNDARY={len(getenv_non_boundary)}")
    print(f"[5]  RAW_SILENT_CATCHES={raw_silent_catches} SILENT_NON_PROBE_CATCHES={len(silent_non_probe)}")
    print(
        f"[6]  RAW_MUTEX_HITS={len(mutex_hits)} MUTEX_GUARD_IMPORTS={mutex_guard_imports} "
        f"TOP_LEVEL_RAW_BOX_GLOBALS={len(top_level_raw_box_globals)} "
        f"TOP_LEVEL_MUTATED_GLOBALS={len(top_level_mutated_globals)} "
        f"UNSYNCHRONIZED_TOP_LEVEL_HASH_TABLES={len(unsynchronized_top_level_hash_tables)} "
        f"TOP_LEVEL_SPINLOCK_GLOBALS={len(top_level_spinlock_globals)} "
        f"CORE_PLANES_SPINLOCK_HITS={len(kernel_profiles_spinlock_hits)} "
        f"RUNTIME_SPINLOCK_HITS={len(runtime_spinlock_hits)} "
        f"GLOBAL_SPINLOCK_HITS={len(global_spinlock_hits)} "
        f"RAW_BOOL_CAS_BUGS={len(raw_bool_cas_bugs)}"
    )
    # Verify live EntropyTreeGovernor / Maxwell's Demon / fail-closed provider wiring
    for req_rel, req_tokens in (
        ("runtime/epistemic-collapse/engine.ss", ("entropy-governor-observe-wave!", "entropy-governor-admit-cold-probe?")),
        ("server/speculative-plane/mode-selector.ss", ("entropy-observer-admissible?", "*sel-maxwell-throttles*")),
        ("runtime/epistemic-collapse/speculative-draft-engine.ss", ("%spec-draft-provider-kind-admissible?",)),
    ):
        if os.path.exists(req_rel):
            with open(req_rel, "r", encoding="utf-8", errors="replace") as rf:
                req_txt = rf.read()
            for tok in req_tokens:
                if tok not in req_txt:
                    entropy_decode_legacy_shackles.append((req_rel, f"missing:{tok}"))
        else:
            entropy_decode_legacy_shackles.append((req_rel, "missing:file"))

    for req_rel, req_tokens in (
        ("std/lease/emmu-slab-storage.ss", ("emmu-slab-arena-closed?", "emmu-seq-released?")),
        ("runtime/epistemic-collapse/epistemic-trace-jit.ss", ("+jit-anonymous-session-key+", "'missing-anchor-window")),
        ("server/http-plane/causal-abduction-bridge.ss", ("schema-parse-structured-abduct-line",)),
    ):
        if os.path.exists(req_rel):
            with open(req_rel, "r", encoding="utf-8", errors="replace") as rf:
                req_txt = rf.read()
            for tok in req_tokens:
                if tok not in req_txt:
                    slab_lifecycle_gossip_abduction_legacy_shackles.append((req_rel, f"missing:{tok}"))
        else:
            slab_lifecycle_gossip_abduction_legacy_shackles.append((req_rel, "missing:file"))

    for req_rel, req_tokens in (
        ("runtime/emmu-kv/epistemic-arena.ss", ("emmu-direct-arena-closed?",)),
        ("runtime/emmu-kv/spec-memo-index.ss", ("smt-direct-index-closed?",)),
        ("runtime/emmu-kv/epoch-continuation-ring.ss", ("epoch-ring-closed-b",)),
        ("runtime/emmu-kv/tier-dram-bank.ss", ("dram-offload-seq-destroyed?", "dram-offload-seq-committed?")),
        ("server/delimited-control/session-timeline-persistence.ss", ("kont-idwr-session-dag-v2",)),
    ):
        if os.path.exists(req_rel):
            with open(req_rel, "r", encoding="utf-8", errors="replace") as rf:
                req_txt = rf.read()
            for tok in req_tokens:
                if tok not in req_txt:
                    atomic_lifecycle_cluster_timeline_legacy_shackles.append((req_rel, f"missing:{tok}"))
        else:
            atomic_lifecycle_cluster_timeline_legacy_shackles.append((req_rel, "missing:file"))

    for req_rel, req_tokens in (
        ("runtime/emmu-kv/short-circuit-mmu.ss", ("(rt-state := rs)",)),
        ("runtime/emmu-kv/offheap-tcp-server.ss", ("(recv-slabs     : :fixnum)", "%srv-atomic-add-seq-cst!")),
        ("runtime/wavefront/graph-dispatch-spec.ss", ("(make-parameter +six-law-track-star-causal-routed-top-m+)",)),
        ("runtime/wavefront/oopp-wave-planner.ss", ("(make-parameter +six-law-track-star-causal-routed-top-m+)", "six-law-head-role-split-allowed?", "six-law-strict-track?")),
    ):
        if os.path.exists(req_rel):
            with open(req_rel, "r", encoding="utf-8", errors="replace") as rf:
                req_txt = rf.read()
            for tok in req_tokens:
                if tok not in req_txt:
                    single_authority_emmu_inline_counter_track_shackles.append((req_rel, f"missing:{tok}"))
        else:
            single_authority_emmu_inline_counter_track_shackles.append((req_rel, "missing:file"))

    for req_rel, req_tokens in (
        ("runtime/epistemic-collapse/engine.ss", ("(.has? actuator .enable-exact-lmhead-pruner!)", "(.has? act .pruner-stats)")),
        ("runtime/epistemic-collapse/features/jacobi-lookahead/device-driver.ss", ("(defstruct jacobi-device-driver", "(struct-out jacobi-device-driver)")),
        ("runtime/wavefront/holographic-moe-corouter.ss", ("holographic-moe-corouter-read-full-silicon-stats!", "read-full-stats!:")),
    ):
        if os.path.exists(req_rel):
            with open(req_rel, "r", encoding="utf-8", errors="replace") as rf:
                req_txt = rf.read()
            for tok in req_tokens:
                if tok not in req_txt:
                    device_agnostic_decode_actuator_jacobi_telemetry_shackles.append((req_rel, f"missing:{tok}"))
        else:
            device_agnostic_decode_actuator_jacobi_telemetry_shackles.append((req_rel, "missing:file"))

    for req_rel, req_tokens in (
        ("runtime/wave-compiler/dynamic-pipeline.ss", ("(def (create-cascade-worker-slab",)),
        ("server/speculative-plane/spec-batch.ss", ("spec-cascade-propose-drafts-with-slab!", "create-cascade-worker-slab")),
        ("runtime/epistemic-collapse/engine.ss", ("suffix-drafter-propose-into!", "latent-propagator-propose-into!")),
        ("runtime/epistemic-collapse/features/epistemic-orchestrator/engine.ss", ("suffix-drafter-propose-into!",)),
    ):
        if os.path.exists(req_rel):
            with open(req_rel, "r", encoding="utf-8", errors="replace") as rf:
                req_txt = rf.read()
            for tok in req_tokens:
                if tok not in req_txt:
                    disjoint_cascade_slab_zero_alloc_proposal_truthful_containment_shackles.append((req_rel, f"missing:{tok}"))
        else:
            disjoint_cascade_slab_zero_alloc_proposal_truthful_containment_shackles.append((req_rel, "missing:file"))

    for req_rel, forbidden_re in (
        ("reasoning/evolution/speculative-mesh.ss", r"\(with-catch\s+void\s*\n?\s*\(lambda\s*\(\)\s*\(EnsembleWireTransport-disconnect-peer!"),
        ("reasoning/evolution/epoch-quorum-consensus.ss", r"\(with-catch\s+\(lambda\s*\(_e\)\s*#f\)\s*\n?\s*\(lambda\s*\(\)\s*\(%host-disconnect-peer!"),
    ):
        if os.path.exists(req_rel):
            with open(req_rel, "r", encoding="utf-8", errors="replace") as rf:
                req_txt = rf.read()
            if re.search(forbidden_re, req_txt):
                disjoint_cascade_slab_zero_alloc_proposal_truthful_containment_shackles.append((req_rel, "silent-disconnect-swallow"))
        else:
            disjoint_cascade_slab_zero_alloc_proposal_truthful_containment_shackles.append((req_rel, "missing:file"))

    for req_rel, req_tokens in (
        ("std/contracts/capability-mop.ss", ("(def (materialize-capability-slice!", "(materialize-capability-slice! cap-proto)", "(materialize-capability-slice! new-proto)", "(materialize-capability-slice! override-proto)")),
        ("std/contracts/host-io-clock-port-capability.ss", ("materialize-capability-slice!",)),
        ("std/contracts/host-os-port-capability.ss", ("materialize-capability-slice!",)),
        ("std/contracts/host-http-port-capability.ss", ("materialize-capability-slice!",)),
        ("std/contracts/host-thread-port-capability.ss", ("materialize-capability-slice!",)),
        ("std/contracts/host-device-port-capability.ss", ("materialize-capability-slice!",)),
        ("std/contracts/host-console-port-capability.ss", ("materialize-capability-slice!",)),
        ("std/contracts/host-crypto-ensemble-port-capability.ss", ("materialize-capability-slice!",)),
        ("std/contracts/host-endpoints-and-paths-capability.ss", ("materialize-capability-slice!",)),
        ("std/contracts/blind-gpu-device-capability.ss", ("materialize-capability-slice!",)),
        ("std/contracts/gpu-tape-capability.ss", ("materialize-capability-slice!",)),
        ("std/contracts/hermetic-world-capability.ss", ("materialize-capability-slice!",)),
        ("std/contracts/execution-platform-port-capability.ss", ("materialize-capability-slice!",)),
        ("std/contracts/host-os-probe-port-capability.ss", ("materialize-capability-slice!",)),
        ("std/contracts/platform-catalog-port-capability.ss", ("materialize-capability-slice!",)),
        ("std/contracts/substrate-isa-caps-port-capability.ss", ("materialize-capability-slice!",)),
        ("std/contracts/substrate-platform-port-capability.ss", ("materialize-capability-slice!",)),
        ("std/contracts/substrate-residency-port-capability.ss", ("materialize-capability-slice!",)),
        ("runtime/inference-engine/execution-engine-protos.ss", ("(for-each force-object",)),
        ("profiles/platforms/platform-profile.ss", ("(for-each force-object",)),
        ("runtime/emmu-kv/objects.ss", ("(for-each force-object",)),
        ("runtime/wavefront/continuation-batch.ss", ("(for-each force-object", "OverlapFiberScheduler.")),
        ("runtime/residency/features/ensemble-peer-rx/rx.ss", ("direct-reply-callback-fault-count", "%direct-reply-callback-faults")),
    ):
        if os.path.exists(req_rel):
            with open(req_rel, "r", encoding="utf-8", errors="replace") as rf:
                req_txt = rf.read()
            for tok in req_tokens:
                if tok not in req_txt:
                    eager_cap_materialization_and_reply_fault_isolation_violations.append((req_rel, f"missing:{tok}"))
        else:
            eager_cap_materialization_and_reply_fault_isolation_violations.append((req_rel, "missing:file"))

    rx_path = "runtime/residency/features/ensemble-peer-rx/rx.ss"
    if os.path.exists(rx_path):
        with open(rx_path, "r", encoding="utf-8", errors="replace") as rf:
            if re.search(r"\(with-catch\s+void\s*\(lambda\s*\(\)\s*\(dp\.callback\b", rf.read()):
                eager_cap_materialization_and_reply_fault_isolation_violations.append((rx_path, "silent-direct-reply-callback-catch"))

    # Transitive pre-publication POO registry materialization & observable persisted
    # regime-champion load-fault isolation (living runtime invariants only).
    transitive_registry_mat_and_regime_load_fault_violations = []
    for req_rel, req_tokens in (
        ("std/types/objects.ss", ("(force-object proto)", "(for-each force-object")),
        ("kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects.ss", ("(force-object proto)", "(force-object p)")),
        ("profiles/inference/model-graph-contract.ss", ("(force-object ModelGraphBase.)",)),
        ("profiles/inference/model-graph-families.ss", ("(force-object %model-proto)", "(for-each force-object")),
        ("profiles/platforms/funcs.ss", ("%materialize-machine-profile!", "(force-object mach)")),
        ("profiles/platforms/universal.ss", ("(for-each force-object",)),
        ("profiles/platforms/apple-silicon-pro.ss", ("(force-object spec)",)),
        ("profiles/platforms/cuda-tensor.ss", ("(force-object spec)",)),
        ("profiles/platforms/objects.ss", ("(for-each force-object",)),
        ("reasoning/evolution/regime-champion-memory.ss", ("load-faults-b", '"load_faults_total"')),
    ):
        if os.path.exists(req_rel):
            with open(req_rel, "r", encoding="utf-8", errors="replace") as rf:
                req_txt = rf.read()
            for tok in req_tokens:
                if tok not in req_txt:
                    transitive_registry_mat_and_regime_load_fault_violations.append((req_rel, f"missing:{tok}"))
        else:
            transitive_registry_mat_and_regime_load_fault_violations.append((req_rel, "missing:file"))

    rcm_path = "reasoning/evolution/regime-champion-memory.ss"
    if os.path.exists(rcm_path):
        with open(rcm_path, "r", encoding="utf-8", errors="replace") as rf:
            if re.search(r"\.load-json!:\s*\(lambda[\s\S]{0,400}\(with-catch\s+\(lambda\s+\(_\)\s+#f\)", rf.read()):
                transitive_registry_mat_and_regime_load_fault_violations.append((rcm_path, "silent-load-json-catch"))

    orch_path = "runtime/residency/cadence-orchestrator.ss"
    if os.path.exists(orch_path):
        with open(orch_path, "r", encoding="utf-8", errors="replace") as rf:
            if re.search(r"\(with-catch\s+void\s*\(lambda\s*\(\)\s*\(\.call\s+regime-mem\s+\.load-json!", rf.read()):
                transitive_registry_mat_and_regime_load_fault_violations.append((orch_path, "silent-orchestrator-load-json-catch"))

    # Actor control-plane fault accounting & eager static POO prototype materialization
    # (living runtime invariants only).
    actor_ctrl_fault_acct_and_mat_violations = []
    for req_rel, req_tokens in (
        (
            "runtime/concurrency/features/adaptive-actor-plan/plan.ss",
            (
                "adaptive-actor-telemetry-probe-faults",
                "adaptive-actor-reply-delivery-faults",
                "telemetry-probe-faults",
                "reply-delivery-faults",
                "(for-each force-object",
            ),
        ),
        (
            "runtime/concurrency/features/adaptive-actor-supervisor/actor-types.ss",
            ("telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 13 1",),
        ),
        (
            "runtime/concurrency/features/actor-dispatch-pool/pool.ss",
            (
                "(force-object ActorDispatchPolicy.)",
                "%pool-inc-reply-fault!",
                "%pool-inc-shutdown-fault!",
                "%fwd-inc-reply-fault!",
                "reply-faults",
                "shutdown-faults",
            ),
        ),
        (
            "server/actor-protocol/serving-convergence-turn.ss",
            ("serving-conv-shutdown-faults",),
        ),
        (
            "server/actor-protocol/serving-convergence-actor.ss",
            (
                "(force-object ServingConvergenceActorCollector.)",
                "shutdown-faults",
                "telemetry-sink-record-slot! default-serving-convergence-telemetry-sink 13 1",
            ),
        ),
        (
            "runtime/concurrency/features/adaptive-actor-supervisor/serving-runtime.ss",
            ("(force-object ServingSupervisorPolicy.)",),
        ),
        (
            "runtime/concurrency/features/topic-directory/types.ss",
            ("(for-each force-object",),
        ),
        (
            "runtime/concurrency/actor-coordination.ss",
            ("(force-object ActorConcurrencyCoordinator.)",),
        ),
        (
            "runtime/concurrency/features/actor-worker-pool/pool.ss",
            ("(force-object ActorWorkerPoolCoordinator.)",),
        ),
        (
            "runtime/concurrency/features/actor-executor/executor.ss",
            ("(for-each force-object",),
        ),
    ):
        if os.path.exists(req_rel):
            with open(req_rel, "r", encoding="utf-8", errors="replace") as rf:
                req_txt = rf.read()
            for tok in req_tokens:
                if tok not in req_txt:
                    actor_ctrl_fault_acct_and_mat_violations.append((req_rel, f"missing:{tok}"))
        else:
            actor_ctrl_fault_acct_and_mat_violations.append((req_rel, "missing:file"))

    for no_silent_rel in (
        "runtime/concurrency/features/adaptive-actor-plan/plan.ss",
        "runtime/concurrency/features/adaptive-actor-supervisor/actor-types.ss",
        "runtime/concurrency/features/actor-dispatch-pool/pool.ss",
        "server/actor-protocol/serving-convergence-actor.ss",
    ):
        if os.path.exists(no_silent_rel):
            with open(no_silent_rel, "r", encoding="utf-8", errors="replace") as rf:
                if re.search(r"\(with-catch\s+void\b", rf.read()):
                    actor_ctrl_fault_acct_and_mat_violations.append((no_silent_rel, "silent-with-catch-void"))

    concurrency_lane_fault_and_atomic_rpc_violations = []
    for req_rel, req_tokens in (
        (
            "dev/proofs/lean/ConcurrencyLaneFaultAccountingAndAtomicRpcSequencingSafety.lean",
            ("theorem multi_step_preserves_lane_and_rpc_safety", "theorem atomic_issue_rpc_seq_preserves_nodup"),
        ),
        (
            "dev/proofs/quint/concurrency_lane_fault_accounting_and_atomic_rpc_sequencing_negative_mutants.qnt",
            ("action stepMut1", "action stepMut5", "val InvSafe"),
        ),
        (
            "dev/sysml/runtime/thread-scheduler/concurrency-lane-fault-accounting-and-atomic-rpc-sequencing.sysml",
            ("package ConcurrencyLaneFaultAccountingAndAtomicRpcSequencing", "part def AtomicRpcSequencerAndPooMaterialization"),
        ),
        (
            "runtime/concurrency/features/worker-io-lane/lane.ss",
            ("io-lane-completion-fault-count", "io-lane-teardown-fault-count", "%io-post-completion-accounted!"),
        ),
        (
            "runtime/concurrency/features/adaptive-actor-plan/plan.ss",
            ("adaptive-actor-lifecycle-faults", "(cons 'lifecycle-faults"),
        ),
        (
            "runtime/concurrency/race-coordinator.ss",
            ("stat-wake-faults", "%rcf-inc-wake-faults!", "(wake_faults ."),
        ),
        (
            "server/actor-protocol/serve-ensemble.ss",
            ("serve-ensemble-teardown-fault-count", "%ensemble-teardown-step!"),
        ),
        (
            "server/actor-protocol/idwr-triplane-tx.ss",
            ("(make-atomic-fxbox 1000)", "(make-atomic-fxbox 2000)", "atomic-fxbox-fetch-add! sb 1", "(for-each force-object"),
        ),
        (
            "server/actor-protocol/idwr-markov-moe-mesh.ss",
            ("(for-each force-object",),
        ),
    ):
        if os.path.exists(req_rel):
            with open(req_rel, "r", encoding="utf-8", errors="replace") as rf:
                req_txt = rf.read()
            for tok in req_tokens:
                if tok not in req_txt:
                    concurrency_lane_fault_and_atomic_rpc_violations.append((req_rel, f"missing:{tok}"))
        else:
            concurrency_lane_fault_and_atomic_rpc_violations.append((req_rel, "missing:file"))

    for no_silent_rel in (
        "runtime/concurrency/features/worker-io-lane/lane.ss",
        "runtime/concurrency/features/adaptive-actor-supervisor/supervisor.ss",
        "runtime/concurrency/features/adaptive-actor-supervisor/serving-runtime.ss",
        "runtime/concurrency/race-coordinator.ss",
        "server/actor-protocol/serve-ensemble.ss",
    ):
        if os.path.exists(no_silent_rel):
            with open(no_silent_rel, "r", encoding="utf-8", errors="replace") as rf:
                if re.search(r"\(with-catch\s+void\b", rf.read()):
                    concurrency_lane_fault_and_atomic_rpc_violations.append((no_silent_rel, "silent-with-catch-void"))

    if os.path.exists("server/actor-protocol/idwr-triplane-tx.ss"):
        with open("server/actor-protocol/idwr-triplane-tx.ss", "r", encoding="utf-8", errors="replace") as rf:
            tx_txt = rf.read()
        if re.search(r"seq-box:\s*\(box\s+", tx_txt) or "(set-box! sb " in tx_txt:
            concurrency_lane_fault_and_atomic_rpc_violations.append(
                ("server/actor-protocol/idwr-triplane-tx.ss", "non-atomic-seq-box")
            )

    # Hard Gate: Concurrency Pool, Fiber Lane & Actor-Protocol Teardown Fault Accounting
    # and Lock-Free Atomic State Visibility (living runtime invariants only).
    concurrency_pool_actor_teardown_and_atomic_state_violations = []
    for zero_silent_tree in ("runtime/concurrency", "server/actor-protocol"):
        if os.path.isdir(zero_silent_tree):
            for rdir, _dirs, fnames in os.walk(zero_silent_tree):
                for fn in sorted(fnames):
                    if not fn.endswith(".ss"):
                        continue
                    relp = os.path.join(rdir, fn)
                    with open(relp, "r", encoding="utf-8", errors="replace") as rf:
                        if re.search(r"\(with-catch\s+void\b", rf.read()):
                            concurrency_pool_actor_teardown_and_atomic_state_violations.append(
                                (relp, "silent-with-catch-void")
                            )

    for req_rel, req_tokens in (
        (
            "runtime/concurrency/features/actor-worker-pool/pool.ss",
            ("actor-worker-pool-teardown-fault-count", "%pool-teardown-step!"),
        ),
        (
            "runtime/concurrency/ws-steal-pool.ss",
            ("stat-teardown-faults", "ws-steal-pool-teardown-fault-count", "(teardown_faults_total ."),
        ),
        (
            "runtime/concurrency/credit-stock.ss",
            ("stat-wakeup-faults-b", "(wakeup-faults ."),
        ),
        (
            "runtime/concurrency/features/fiber-continuation-lane/lane.ss",
            ("%lane-c-slot-rollback-drop-fault", "actor-exec-lane-c-rollback-drop-faults", '"lane_c_rollback_drop_faults"'),
        ),
        (
            "server/actor-protocol/idwr-formal-oracles.ss",
            ("idwr-tcp-teardown-fault-count", "(run-box (make-atomic-fxbox 1))", "%idwr-tcp-teardown-step!"),
        ),
        (
            "server/actor-protocol/idwr-mesh-actor.ss",
            ("idwr-mesh-actor-teardown-fault-count", "(hdl-b (make-atomic-box #f))", "%idwr-mesh-actor-fault-step!"),
        ),
        (
            "server/actor-protocol/engine-fast-lanes.ss",
            ("engine-companion-teardown-fault-count", "%engine-companion-teardown-step!"),
        ),
        (
            "server/actor-protocol/cluster-race-quorum-dispatch.ss",
            ("cluster-waiter-cancel-fault-count", "(win-node-box (make-atomic-box #f))", '(win-json-box (make-atomic-box ""))'),
        ),
        (
            "server/actor-protocol/cluster-placement.ss",
            ("(make-atomic-box #f)", "atomic-box-set! b hook"),
        ),
        (
            "server/actor-protocol/serving-convergence-actor.ss",
            ("(sup-box   (make-atomic-box #f))", "atomic-box-set! sup-box sup"),
        ),
        (
            "server/actor-protocol/idwr-markov-moe-mesh.ss",
            (
                "obs-box:       (make-atomic-fxbox 0)",
                "pred-box:      (make-atomic-fxbox 0)",
                "atomic-box-swap! (.@ act exec-box) #f",
                "atomic-box-swap! (.@ sc sched-box) #f",
                "(force-object inst)",
            ),
        ),
        (
            "server/actor-protocol/idwr-triplane-tx.ss",
            ("(force-object inst)",),
        ),
    ):
        if os.path.exists(req_rel):
            with open(req_rel, "r", encoding="utf-8", errors="replace") as rf:
                req_txt = rf.read()
            for tok in req_tokens:
                if tok not in req_txt:
                    concurrency_pool_actor_teardown_and_atomic_state_violations.append((req_rel, f"missing:{tok}"))
        else:
            concurrency_pool_actor_teardown_and_atomic_state_violations.append((req_rel, "missing:file"))

    for non_atomic_rel, bad_pat in (
        ("server/actor-protocol/idwr-formal-oracles.ss", r"\(run-box\s+\(box\b"),
        ("server/actor-protocol/idwr-mesh-actor.ss", r"\(hdl-b\s+\(box\b"),
        ("server/actor-protocol/cluster-race-quorum-dispatch.ss", r"\(win-(?:node|json)-box\s+\(box\b"),
        ("server/actor-protocol/serving-convergence-actor.ss", r"\(sup-box\s+\(box\b"),
        ("server/actor-protocol/idwr-markov-moe-mesh.ss", r"(?:obs|pred|pager|exec|active-big|sched)-box:\s*\(box\b"),
    ):
        if os.path.exists(non_atomic_rel):
            with open(non_atomic_rel, "r", encoding="utf-8", errors="replace") as rf:
                if re.search(bad_pat, rf.read()):
                    concurrency_pool_actor_teardown_and_atomic_state_violations.append(
                        (non_atomic_rel, "non-atomic-shared-box")
                    )

    # Hard Gate: HTTP-Plane & Scheduler-Plane Fault Accounting, Atomic State Boxes,
    # and Eager POO Prototype Materialization (living runtime invariants only).
    http_and_scheduler_plane_violations = []
    for hardened_tree in ("server/http-plane", "server/scheduler-plane"):
        if os.path.isdir(hardened_tree):
            for rdir, _dirs, fnames in os.walk(hardened_tree):
                for fn in sorted(fnames):
                    if not fn.endswith(".ss"):
                        continue
                    relp = os.path.join(rdir, fn)
                    with open(relp, "r", encoding="utf-8", errors="replace") as rf:
                        txt = rf.read()
                    if re.search(r"\(with-catch\s+void\b", txt):
                        http_and_scheduler_plane_violations.append((relp, "silent-with-catch-void"))
                    if re.search(r"\(box\b|set-box!", txt):
                        http_and_scheduler_plane_violations.append((relp, "non-atomic-box"))
                    if not fn.endswith("interface.ss") and fn != "build.ss":
                        for pdef in re.findall(r"^\(\.def\s+\(?([A-Za-z0-9_.*+-]+)", txt, re.M):
                            if f"force-object {pdef}" not in txt and not re.search(
                                rf"for-each\s+force-object\s+\(list[^)]*\b{re.escape(pdef)}", txt
                            ):
                                http_and_scheduler_plane_violations.append((relp, f"unforced-proto:{pdef}"))

    for req_rel, req_tokens in (
        (
            "server/http-plane/single-machine-residency-bootstrap.ss",
            ("residency-bootstrap-teardown-fault-count", "%residency-teardown-step!"),
        ),
        (
            "server/http-plane/causal-ir-serving-state.ss",
            ("causal-ir-release-fault-count", "%cir-release-step!", "(release-faults"),
        ),
        (
            "server/http-plane/kontinuum-serve.ss",
            ("serve-shutdown-fault-count", "%serve-shutdown-step!"),
        ),
        (
            "server/http-plane/http-five-tier-router.ss",
            ("http-five-tier-distill-fault-count", "%invoke-distill-hook-accounted!", '"distill_hook_faults"'),
        ),
        (
            "server/http-plane/features/causal-operator/objects.ss",
            ("star-root-slot-release-fault-count", "%star-root-release-slot-safe!", "(force-object inst)"),
        ),
        (
            "server/http-plane/byzantine-gossip-peer-client.ss",
            ("byzantine-gossip-peer-close-fault-count", "(timed-out? (make-atomic-fxbox 0))"),
        ),
        (
            "server/http-plane/tile-crucible-serving.ss",
            ("quiescent-turn-unwind-fault-count", '"turn_unwind_faults"'),
        ),
        (
            "server/http-plane/causal-ir-serving-executor.ss",
            ("causal-ir-sse-done-fault-count", "%cir-sse-done-faults-box"),
        ),
        (
            "server/scheduler-plane/cadence-evolution-bootstrap.ss",
            ("(active-lw-b  (make-atomic-box init-lw))", "(active-res-b (make-atomic-box min-res))"),
        ),
    ):
        if os.path.exists(req_rel):
            with open(req_rel, "r", encoding="utf-8", errors="replace") as rf:
                req_txt = rf.read()
            for tok in req_tokens:
                if tok not in req_txt:
                    http_and_scheduler_plane_violations.append((req_rel, f"missing:{tok}"))
        else:
            http_and_scheduler_plane_violations.append((req_rel, "missing:file"))

    # Residency transport, IDWR mesh, and cadence orchestrator fault accounting,
    # atomic visibility, and eager POO materialization hard gate.
    residency_transport_mesh_cadence_violations = []
    _rtmc_silent_files = (
        "runtime/residency/features/ensemble-host/host.ss",
        "runtime/residency/features/ensemble-peer-tx/tx.ss",
        "runtime/residency/features/ensemble-peer-rx/rx.ss",
        "runtime/residency/features/idwr-mesh/full-rt-rpc.ss",
        "runtime/residency/features/idwr-span-stream/span-stream.ss",
        "runtime/residency/features/idwr-mesh/actor-amb.ss",
        "runtime/residency/cadence-orchestrator.ss",
    )
    for rel in _rtmc_silent_files:
        if not os.path.exists(rel):
            residency_transport_mesh_cadence_violations.append((rel, "missing:file"))
            continue
        with open(rel, "r", encoding="utf-8", errors="replace") as rf:
            txt = rf.read()
        if re.search(r"\(with-catch\s+void\b", txt):
            residency_transport_mesh_cadence_violations.append((rel, "silent-catch"))

    if os.path.exists("runtime/residency/cadence-orchestrator.ss"):
        with open("runtime/residency/cadence-orchestrator.ss", "r", encoding="utf-8", errors="replace") as rf:
            cad_txt = rf.read()
        if re.search(r"\((?:box|set-box!|unbox)\b", cad_txt):
            residency_transport_mesh_cadence_violations.append(
                ("runtime/residency/cadence-orchestrator.ss", "non-atomic-box")
            )

    for req_rel, req_tokens in (
        (
            "runtime/residency/features/ensemble-host/host.ss",
            ("ensemble-host-teardown-fault-count", "%ensemble-host-teardown-step!", "(teardown-faults ."),
        ),
        (
            "runtime/residency/features/ensemble-peer-tx/tx.ss",
            ("ensemble-peer-tx-fault-count", "%ensemble-tx-step!"),
        ),
        (
            "runtime/residency/features/ensemble-peer-rx/rx.ss",
            ("ensemble-peer-rx-teardown-fault-count", "%ensemble-rx-teardown-step!", "(force-object TransportDisconnectPolicy.)"),
        ),
        (
            "runtime/residency/features/idwr-mesh/full-rt-rpc.ss",
            ("full-rt-rpc-io-fault-count", "%full-rt-rpc-step!"),
        ),
        (
            "runtime/residency/features/idwr-span-stream/span-stream.ss",
            ("full-rt-span-cleanup-fault-count", "%full-rt-span-cleanup-step!", "(cleanup-faults"),
        ),
        (
            "runtime/residency/features/idwr-mesh/actor-amb.ss",
            ("memtree-journal-cleanup-fault-count", "(force-object m)"),
        ),
        (
            "runtime/residency/features/idwr-mesh/ascent-mesh.ss",
            ("(force-object AscentPrunerEngine.)", "(force-object AscentCdclCriticEngine.)", "(force-object e)", "(force-object sm)"),
        ),
        (
            "runtime/residency/features/idwr-mesh/engine-mesh.ss",
            ("(force-object EpistemicEngine.)", "(force-object EpistemicEngineMesh.)", "(force-object m)"),
        ),
        (
            "runtime/residency/features/idwr-mesh/epoch-burst-decoder.ss",
            ("(force-object EpochBurstDecoder.)", "(force-object d)"),
        ),
        (
            "runtime/residency/features/idwr-mesh/sparse-pager.ss",
            ("(force-object SparseMmapPagerEngine.)", "(force-object p)"),
        ),
        (
            "runtime/residency/cadence-orchestrator.ss",
            ("cadence-orchestrator-fault-count", "%cadence-fault-step!", "(force-object CadenceOrchestratorProto.)", '"orchestrator_faults"'),
        ),
    ):
        if os.path.exists(req_rel):
            with open(req_rel, "r", encoding="utf-8", errors="replace") as rf:
                req_txt = rf.read()
            for tok in req_tokens:
                if tok not in req_txt:
                    residency_transport_mesh_cadence_violations.append((req_rel, f"missing:{tok}"))
        else:
            residency_transport_mesh_cadence_violations.append((req_rel, "missing:file"))

    # Entire runtime/residency/ zero-silent-catch, atomic KV-disk res-box handoff,
    # and eager POO materialization hard gate.
    residency_storage_session_actor_violations = []
    for root_d, _dirs, fnames in os.walk("runtime/residency"):
        for fn in sorted(fnames):
            if not fn.endswith(".ss"):
                continue
            rel = os.path.join(root_d, fn)
            with open(rel, "r", encoding="utf-8", errors="replace") as rf:
                txt = rf.read()
            if re.search(r"\(with-catch\s+void\b", txt):
                residency_storage_session_actor_violations.append((rel, "silent-catch"))

    if os.path.exists("runtime/residency/features/kv-disk-store/store.ss"):
        with open("runtime/residency/features/kv-disk-store/store.ss", "r", encoding="utf-8", errors="replace") as rf:
            kds_txt = rf.read()
        if re.search(r"\((?:box|set-box!|unbox)\b", kds_txt):
            residency_storage_session_actor_violations.append(
                ("runtime/residency/features/kv-disk-store/store.ss", "non-atomic-box")
            )

    for req_rel, req_tokens in (
        ("runtime/residency/delta-strata-safetensors.ss", ("delta-strata-tmp-cleanup-fault-count",)),
        ("runtime/residency/peft-adapter-bundle.ss", ("peft-adapter-bundle-tmp-cleanup-fault-count", "(force-object PeftAdapterBundleProto.)", "(force-object o)")),
        ("runtime/residency/stratum-lazy-exporter.ss", ("stratum-exporter-tmp-cleanup-fault-count",)),
        ("runtime/residency/features/cartridge-plane/bank.ss", ("cartridge-bank-tmp-cleanup-fault-count", '"tmp_cleanup_faults"')),
        ("runtime/residency/features/policy-timeline/timeline.ss", ("policy-timeline-tmp-cleanup-fault-count", "(force-object PolicyBoundTimelineProto.)", "(force-object o)")),
        ("runtime/residency/device-shadow-anchor-bridge.ss", ("metal-shadow-anchor-teardown-fault-count", "(teardown-faults", "(force-object MetalShadowAnchorPolicy.)", "(force-object MetalShadowAnchorCoordinatorProto.)", "(force-object o)")),
        ("runtime/residency/dram-tier-cascade-coordinator.ss", ("dram-tier-cascade-teardown-fault-count", '"teardown_faults"', "(force-object DramTierCascadePolicy.)", "(force-object DramTierCascadeCoordinatorProto.)", "(force-object o)")),
        ("runtime/residency/features/subspace-head-bank/bank.ss", ("subspace-head-bank-close-fault-count",)),
        ("runtime/residency/features/moe-strata-cache/cache.ss", ("moe-strata-lane-release-fault-count", "%moe-release-cpu-lane!", '"lane_release_faults"')),
        ("runtime/residency/features/kv-disk-store/store.ss", ("kv-disk-completion-wait-fault-count", "%disk-await-comp!", '"completion_wait_faults"', "(make-atomic-box (cons #f 0))", "atomic-box-swap! res-box")),
        ("runtime/residency/features/kv-slice-worker/worker.ss", ("kv-slice-completion-post-fault-count", "%kv-slice-post-completion!")),
        ("runtime/residency/features/layer-stream-coherency/layer-slice-continuation.ss", ("layer-slice-abort-drain-fault-count", "%slice-abort-drain-step!", '"slice_abort_drain_faults"')),
        ("runtime/residency/features/offheap-session/session.ss", ("offheap-session-teardown-fault-count", "%offheap-session-teardown-step!")),
        ("runtime/residency/features/offheap-session/branch-steal-mesh.ss", ("branch-steal-teardown-fault-count", "%branch-steal-teardown-step!")),
        ("runtime/residency/features/offheap-session/merkle-kv-prefix.ss", ("merkle-kv-teardown-fault-count", "%merkle-kv-teardown-step!")),
        ("runtime/residency/features/request-cascade/single-flight-forest.ss", ("single-flight-teardown-fault-count", "%single-flight-teardown-step!")),
        ("runtime/residency/features/request-cascade/spec-memo-tree.ss", ("spec-memo-teardown-fault-count", "%spec-memo-teardown-step!")),
        ("runtime/residency/features/span-serving-actors/actor.ss", ("span-kernel-fault-count", "%span-kernel-step!", "(force-object SpanKernelTelemetryCollector.)")),
        ("runtime/residency/features/hole-dag-actors/actor.ss", ("mcone-hole-teardown-fault-count", "(force-object MConeHoleActorTelemetryCollector.)")),
        ("runtime/residency/features/triple-overlap-scheduler/scheduler.ss", ("triple-overlap-teardown-fault-count", "%triple-overlap-teardown-step!")),
        ("runtime/residency/features/expert-mesh/bridge.ss", ("expert-mesh-gossip-teardown-fault-count", "(force-object o)")),
    ):
        if os.path.exists(req_rel):
            with open(req_rel, "r", encoding="utf-8", errors="replace") as rf:
                req_txt = rf.read()
            for tok in req_tokens:
                if tok not in req_txt:
                    residency_storage_session_actor_violations.append((req_rel, f"missing:{tok}"))
        else:
            residency_storage_session_actor_violations.append((req_rel, "missing:file"))

    # Global production zero-silent-void-catch and cross-thread atomic handoff hard gate.
    global_prod_silent_void_and_atomic_handoff_violations = []
    silent_void_pat = re.compile(
        r"\(with-catch\s+(?:void\b|\(lambda\s+(?:\([^)]*\)|[A-Za-z0-9_?!-]+)\s+\(void\)\s*\))"
    )
    for plane in TOP_DIRS:
        if not os.path.isdir(plane):
            continue
        for root_d, _dirs, fnames in os.walk(plane):
            for fn in sorted(fnames):
                if not fn.endswith(".ss"):
                    continue
                rel = os.path.join(root_d, fn)
                with open(rel, "r", encoding="utf-8", errors="replace") as rf:
                    txt = rf.read()
                if silent_void_pat.search(txt):
                    global_prod_silent_void_and_atomic_handoff_violations.append(
                        (rel, "silent-void-catch")
                    )

    for req_rel, req_tokens in (
        (
            "std/contracts/host-os-port-capability.ss",
            (
                "host-os-port-fault-count",
                "reset-host-os-port-fault-count!",
                "(out-box (make-atomic-box \"\"))",
                "(atomic-box-set! out-box",
                "(atomic-box-ref out-box (memory-order acquire))",
            ),
        ),
        (
            "server/idwr-mesh/remote-moe-worker.ss",
            (
                "remote-moe-worker-fault-count",
                "reset-remote-moe-worker-fault-count!",
                "(run-box (make-atomic-fxbox 1))",
                "(atomic-fxbox-take-flag! run-box)",
                "(atomic-fxbox-ref run-box (memory-order acquire))",
            ),
        ),
        (
            "server/idwr-mesh/remote-moe-worker-client.ss",
            (
                "remote-moe-worker-client-fault-count",
                "reset-remote-moe-worker-client-fault-count!",
                "seq-box:   (make-atomic-fxbox 100)",
            ),
        ),
    ):
        if os.path.exists(req_rel):
            with open(req_rel, "r", encoding="utf-8", errors="replace") as rf:
                req_txt = rf.read()
            for tok in req_tokens:
                if tok not in req_txt:
                    global_prod_silent_void_and_atomic_handoff_violations.append(
                        (req_rel, f"missing:{tok}")
                    )
        else:
            global_prod_silent_void_and_atomic_handoff_violations.append((req_rel, "missing:file"))

    # Global production zero-silent-exception-catcher and cross-thread atomic box handoff gate:
    # Enforce zero silent `(with-exception-catcher (lambda (...) <const>) ...)` across ALL
    # production `.ss` files in `TOP_DIRS`, and verify release/acquire atomic handoffs across
    # all worker/actor/nursery/router cross-thread boxes.
    global_prod_silent_exc_and_cross_thread_box_violations = []
    rx_silent_exc_catcher = re.compile(
        r"\(with-exception-catcher\s+(?:void|\(lambda\s*(?:\([^)]*\)|[A-Za-z0-9_?!-]+)\s*(?:#f|#t|0|0\.0|-1|\"\"|'\(\)|\(void\)|\(list\)|\(values\s+#f(?:\s+#f)+\))\s*\))"
    )
    for top_dir in TOP_DIRS:
        if not os.path.isdir(top_dir):
            continue
        for dp, _, fns in os.walk(top_dir):
            for fn in sorted(fns):
                if not fn.endswith(".ss"):
                    continue
                fp = os.path.join(dp, fn)
                with open(fp, "r", encoding="utf-8", errors="replace") as f:
                    src = f.read()
                for m in rx_silent_exc_catcher.finditer(src):
                    ln = src[:m.start()].count("\n") + 1
                    global_prod_silent_exc_and_cross_thread_box_violations.append(
                        (fp, f"silent-with-exception-catcher:L{ln}")
                    )

    for req_rel, req_tokens in (
        (
            "runtime/emmu-kv/convergence-zerospill-wave.ss",
            (
                "(stage0-done (make-atomic-fxbox 0))",
                "(atomic-fxbox-fetch-add! stage0-done 1 (memory-order relaxed))",
                "(atomic-fxbox-ref stage0-done (memory-order acquire))",
            ),
        ),
        (
            "runtime/residency/features/bitplane-fastweight-actors/actor.ss",
            (
                "(sup-box   (make-atomic-box #f))",
                "(atomic-box-ref sup-box (memory-order acquire))",
                "(atomic-box-compare-and-swap! sup-box #f sup (memory-order release))",
            ),
        ),
        (
            "runtime/residency/features/bitplane-fastweight-actors/turn-exec.ss",
            (
                "(res-box (make-atomic-box (cons #f 'uninitialized)))",
                "(b1-box (make-atomic-box #f))",
                "(b2-box (make-atomic-box #f))",
            ),
        ),
        (
            "runtime/residency/features/hole-dag-actors/turn-exec.ss",
            (
                "(coalescer-info-b (make-atomic-box (vector 0 0 0)))",
                "(atomic-box-set! coalescer-info-b",
                "(atomic-box-ref coalescer-info-b (memory-order acquire))",
            ),
        ),
        (
            "server/delta-strata/async-microkernel-wave.ss",
            (
                "(s1-box    (make-atomic-box #f))",
                "(s2p-box   (make-atomic-box #f))",
                "(s2d-box   (make-atomic-box #f))",
            ),
        ),
        (
            "server/idwr-mesh/online-compaction-stress.ss",
            (
                "(w1-box (make-atomic-box #f))",
                "(w2-box (make-atomic-box #f))",
                "(w3-box (make-atomic-box #f))",
                "(w4-box (make-atomic-box #f))",
            ),
        ),
        (
            "server/delimited-control/http-sse.ss",
            (
                "host-http-server-start!",
                "host-http-server-stop!",
                "(atomic-box-take! (.@ gw srv-atomic))",
            ),
        ),
        (
            "server/idwr-mesh/cluster-router-epp-state.ss",
            (
                "running-box:                   (make-atomic-box #f)",
                "srv-thread-box:                (make-atomic-box #f)",
            ),
        ),
        (
            "server/idwr-mesh/cluster-router-epp-http.ss",
            (
                "cluster-router-epp-http-fault-count",
                "(atomic-box-set! (.@ r running-box) #t (memory-order release))",
                "(atomic-box-set! (.@ r srv-thread-box) th (memory-order release))",
            ),
        ),
        (
            "server/idwr-mesh/cluster-health-rebalance.ss",
            (
                "cluster-health-rebalance-fault-count",
                "watch-thread-box:     (make-atomic-box #f)",
                "(atomic-box-ref (.@ r running-box) (memory-order acquire))",
            ),
        ),
    ):
        if os.path.exists(req_rel):
            with open(req_rel, "r", encoding="utf-8", errors="replace") as rf:
                req_txt = rf.read()
            for tok in req_tokens:
                if tok not in req_txt:
                    global_prod_silent_exc_and_cross_thread_box_violations.append(
                        (req_rel, f"missing:{tok}")
                    )
        else:
            global_prod_silent_exc_and_cross_thread_box_violations.append((req_rel, "missing:file"))

    # Global production zero-runtime-silent-fallback-with-catch gate +
    # universal exception accounting & direct capability binding gate:
    # Enforce across all 8 production planes outside sibling-active directories:
    #   1. Zero runtime silent-fallback `(with-catch (lambda (...) <const>) ...)`.
    #   2. Zero compile-time `cond-expand` `import-module` capability probes.
    #   3. Zero dead `'portable-control` / `'portable-threads` runtime union branches.
    #   4. Zero unaccounted unused-arg `with-catch`, `try/catch`, or aborting
    #      `with-exception-handler` sites anywhere across all 8 planes.
    global_prod_runtime_silent_fallback_catch_violations = []
    global_prod_universal_exc_and_direct_cap_violations = []
    sibling_active_prefixes = ("runtime/inference-context/", "kernel/tile-pipeline/")
    rx_cap_probe = re.compile(r"\(cond-expand\b[\s\S]{0,140}?import-module")
    rx_dead_portable = re.compile(r"'(?:portable-control|portable-threads)\b")
    rx_exc_acct = re.compile(
        r"(record-fault|fault-count|fault!|atomic-fxbox|atomic-inc|log-|warn|error|raise|fail|abort|"
        r"err\b|status|reason|ok:\s*#f|error:|rejected|telemetry-sink-record-slot|fx-counter-add!|"
        r"%lane-c-add!|%rcf-inc-|%ws-inc-|%lrs-rec!|%store-bump-atomic!)"
    )

    def _find_sexpr_end_c9(s, start):
        depth = 0
        in_str = False
        esc = False
        i = start
        n = len(s)
        while i < n:
            ch = s[i]
            if in_str:
                if esc:
                    esc = False
                elif ch == "\\":
                    esc = True
                elif ch == '"':
                    in_str = False
            else:
                if ch == '"':
                    in_str = True
                elif ch == "(":
                    depth += 1
                elif ch == ")":
                    depth -= 1
                    if depth == 0:
                        return i + 1
            i += 1
        return n

    for top_dir in TOP_DIRS:
        if not os.path.isdir(top_dir):
            continue
        for dp, _, fns in os.walk(top_dir):
            for fn in sorted(fns):
                if not fn.endswith(".ss"):
                    continue
                fp = os.path.join(dp, fn)
                if any(fp.startswith(p) for p in sibling_active_prefixes):
                    continue
                with open(fp, "r", encoding="utf-8", errors="replace") as f:
                    raw_src = f.read()
                flines = raw_src.splitlines()
                code_lines = [strip_comments(x) for x in flines]
                full_code = "\n".join(code_lines)

                for idx, code in enumerate(code_lines, 1):
                    if "with-catch" in code or "with-exception-catcher" in code:
                        pair = " ".join(
                            x.strip() for x in code_lines[idx - 1 : min(len(code_lines), idx + 1)]
                        )
                        if rx_silent_catch.search(code) or rx_silent_catch.search(pair):
                            global_prod_runtime_silent_fallback_catch_violations.append(
                                (fp, f"runtime-silent-fallback-catch:L{idx}")
                            )

                if rx_cap_probe.search(full_code):
                    global_prod_universal_exc_and_direct_cap_violations.append(
                        (fp, "cond-expand-import-module-probe")
                    )
                if rx_dead_portable.search(full_code):
                    global_prod_universal_exc_and_direct_cap_violations.append(
                        (fp, "dead-portable-runtime-branch")
                    )

                for wm in re.finditer(r"\(with-catch\s+\(lambda\s+\(([^()\s]+)\)", full_code):
                    arg = wm.group(1)
                    l_start = full_code.find("(lambda", wm.start())
                    l_end = _find_sexpr_end_c9(full_code, l_start)
                    l_expr = full_code[l_start:l_end]
                    body = l_expr[l_expr.find(")") + 1 : -1].strip()
                    arg_used = bool(
                        re.search(
                            r"(?<![\w\-?!/*+<>=$%])" + re.escape(arg) + r"(?![\w\-?!/*+<>=$%])",
                            body,
                        )
                    )
                    if not arg_used and not rx_exc_acct.search(body):
                        ln = full_code[: wm.start()].count("\n") + 1
                        global_prod_universal_exc_and_direct_cap_violations.append(
                            (fp, f"unaccounted-with-catch:L{ln}")
                        )

                for tm in re.finditer(r"\(catch\s+\(([^()\s]+)\)", full_code):
                    arg = tm.group(1)
                    c_end = _find_sexpr_end_c9(full_code, tm.start())
                    c_expr = full_code[tm.start() : c_end]
                    body = c_expr[c_expr.find(")") + 1 : -1].strip()
                    arg_used = bool(
                        re.search(
                            r"(?<![\w\-?!/*+<>=$%])" + re.escape(arg) + r"(?![\w\-?!/*+<>=$%])",
                            body,
                        )
                    )
                    if not arg_used and not rx_exc_acct.search(body):
                        ln = full_code[: tm.start()].count("\n") + 1
                        global_prod_universal_exc_and_direct_cap_violations.append(
                            (fp, f"unaccounted-try-catch:L{ln}")
                        )

                for hm in re.finditer(
                    r"\(with-exception-handler\s+\(lambda\s+\(([^()\s]+)\)", full_code
                ):
                    arg = hm.group(1)
                    l_start = full_code.find("(lambda", hm.start())
                    l_end = _find_sexpr_end_c9(full_code, l_start)
                    l_expr = full_code[l_start:l_end]
                    body = l_expr[l_expr.find(")") + 1 : -1].strip()
                    arg_used = bool(
                        re.search(
                            r"(?<![\w\-?!/*+<>=$%])" + re.escape(arg) + r"(?![\w\-?!/*+<>=$%])",
                            body,
                        )
                    )
                    if (
                        not arg_used
                        and "abort-to-control-prompt" in body
                        and not re.search(r"(record-fault|fault-count|fault!|atomic-fxbox|fx-counter-add!)", body)
                    ):
                        ln = full_code[: hm.start()].count("\n") + 1
                        global_prod_universal_exc_and_direct_cap_violations.append(
                            (fp, f"unaccounted-aborting-exception-handler:L{ln}")
                        )

    # Global defstruct atomic cell, Okasaki serving FIFO, and timeout callback atomic flag gate
    global_prod_defstruct_atomic_and_fifo_violations = []
    _ds_accessors = set()
    _ds_struct_fields = {}
    _c10_code_cache = []
    for top_dir in TOP_DIRS:
        if not os.path.isdir(top_dir):
            continue
        for dp, _, fns in os.walk(top_dir):
            for fn in sorted(fns):
                if not fn.endswith(".ss") or fn == "build.ss":
                    continue
                fp = os.path.join(dp, fn)
                if any(fp.startswith(p) for p in sibling_active_prefixes):
                    continue
                with open(fp, "r", encoding="utf-8", errors="replace") as f:
                    full_code = "\n".join(strip_comments(x) for x in f.read().splitlines())
                _c10_code_cache.append((fp, full_code))
                for dm in re.finditer(
                    r"\(defstruct\s+(?:\(([^\s()]+)\s+[^\s()]+\)|([^\s()]+))\s*\(([^)]*)\)",
                    full_code,
                    re.S,
                ):
                    sname = dm.group(1) or dm.group(2)
                    flds = re.findall(r"[a-zA-Z0-9_%?!*+/<>=-]+", dm.group(3))
                    _ds_struct_fields[sname] = (fp, flds)
                    for fl in flds:
                        _ds_accessors.add(f"{sname}-{fl}")

    for fp, full_code in _c10_code_cache:
        if re.search(r"\((?:set-box!|unbox)(?=[\s()])", full_code):
            for bm in re.finditer(r"\((?:set-box!|unbox)\s+\(([^\s()]+)", full_code):
                if bm.group(1) in _ds_accessors:
                    ln = full_code[: bm.start()].count("\n") + 1
                    global_prod_defstruct_atomic_and_fifo_violations.append(
                        (fp, f"defstruct-raw-box-accessor:{bm.group(1)}:L{ln}")
                    )
            for dm2 in re.finditer(
                r"\((?:set-box!|unbox)\s+[a-zA-Z0-9_-]+\.([a-zA-Z0-9_%?!*+/<>=-]+)",
                full_code,
            ):
                fld = dm2.group(1)
                for sname, (drel, flds) in _ds_struct_fields.items():
                    if fld in flds and (drel == fp or sname in full_code):
                        ln = full_code[: dm2.start()].count("\n") + 1
                        global_prod_defstruct_atomic_and_fifo_violations.append(
                            (fp, f"defstruct-raw-box-dot:{sname}.{fld}:L{ln}")
                        )
                        break
        if fp.startswith("server/") and re.search(r"\((?:set-car!|set-cdr!)(?=[\s()])", full_code):
            global_prod_defstruct_atomic_and_fifo_violations.append(
                (fp, "server-mutable-cons-fifo")
            )
        if "input-port-timeout-set!" in full_code and re.search(r"\(set-box!(?=[\s()])", full_code):
            global_prod_defstruct_atomic_and_fifo_violations.append(
                (fp, "timeout-callback-raw-box")
            )

    # Global POO-slot, struct dot-field, and mesh-serving governor atomic cell gate
    global_prod_poo_slot_atomic_cell_violations = []
    _rx_poo_dot_box = re.compile(r"\((?:unbox|set-box!)\s+\(\.@\b")
    _rx_poo_slot_init_box = re.compile(r"[A-Za-z0-9_?!*+<>=/-]+:\s*\(box(?=[\s)])")
    _rx_router_aref_box = re.compile(r"\((?:unbox|set-box!)\s+\(router-aref\b")
    _rx_struct_dot_box = re.compile(r"\((?:unbox|set-box!)\s+[A-Za-z0-9_-]+\.[A-Za-z0-9_?!*+<>=/-]+")
    _rx_raw_box_any = re.compile(r"\((?:box|unbox|set-box!)(?=[\s)])")
    for fp, full_code in _c10_code_cache:
        if _rx_poo_dot_box.search(full_code):
            global_prod_poo_slot_atomic_cell_violations.append((fp, "poo-slot-raw-box-op"))
        if _rx_poo_slot_init_box.search(full_code):
            global_prod_poo_slot_atomic_cell_violations.append((fp, "poo-slot-raw-box-init"))
        if _rx_router_aref_box.search(full_code):
            global_prod_poo_slot_atomic_cell_violations.append((fp, "router-aref-raw-box"))
        if _rx_struct_dot_box.search(full_code):
            global_prod_poo_slot_atomic_cell_violations.append((fp, "struct-dot-field-raw-box"))
        if fp in (
            "runtime/emmu-kv/mesh-serving-sync-governor.ss",
            "runtime/residency/host-load-balancer.ss",
            "reasoning/evolution/wave-window-meter.ss",
        ) and _rx_raw_box_any.search(full_code):
            global_prod_poo_slot_atomic_cell_violations.append((fp, "governor-or-meter-raw-box"))

    # Global zero-raw-box atomic cell gate across all non-sibling production planes
    global_prod_raw_box_violations = []
    _rx_raw_box_op_or_type = re.compile(r"(?:\(\s*(?:unbox|set-box!|box\?)(?=[\s)])|:\s*:box\b)")
    _rx_raw_box_tok = re.compile(r'[\(\)\[\]]|[^\s\(\)\[\]]+')
    for fp, full_code in _c10_code_cache:
        if _rx_raw_box_op_or_type.search(full_code):
            global_prod_raw_box_violations.append((fp, "raw-box-op-or-type"))
            continue
        if re.search(r"\(\s*box(?=[\s)])", full_code):
            # Lightweight S-expr check to distinguish real `(box expr)` calls from let/def bindings named `box`
            toks = _rx_raw_box_tok.findall(full_code)
            ti, tn = 0, len(toks)
            def _parse_n():
                nonlocal ti
                t = toks[ti]
                if t in ("(", "["):
                    cl = ")" if t == "(" else "]"
                    ti += 1
                    xs = []
                    while ti < tn and toks[ti] != cl:
                        xs.append(_parse_n())
                    if ti < tn:
                        ti += 1
                    return xs
                ti += 1
                return t
            def _has_real_box(nd, in_bind=False, in_sig=False):
                if not isinstance(nd, list) or not nd:
                    return False
                hd = nd[0] if isinstance(nd[0], str) else None
                if in_bind:
                    return any(
                        _has_real_box(sub)
                        for b in nd
                        for sub in (b[1:] if isinstance(b, list) and len(b) >= 2 else [b])
                    )
                if in_sig:
                    for arg in nd[1:]:
                        if isinstance(arg, list) and len(arg) >= 2:
                            if isinstance(arg[1], str) and arg[1] in (":", ":~"):
                                continue
                            if any(_has_real_box(sub) for sub in arg[1:]):
                                return True
                    return False
                if hd in ("let", "let*", "letrec", "letrec*", "let-values", "let*-values", "parameterize", "do"):
                    idx = 2 if (hd == "let" and len(nd) > 1 and isinstance(nd[1], str)) else 1
                    if idx < len(nd) and isinstance(nd[idx], list):
                        if _has_real_box(nd[idx], in_bind=True):
                            return True
                        idx += 1
                    return any(_has_real_box(sub) for sub in nd[idx:])
                if hd in ("def", "define", "def*") and len(nd) >= 2 and isinstance(nd[1], list):
                    return _has_real_box(nd[1], in_sig=True) or any(_has_real_box(sub) for sub in nd[2:])
                if hd in ("lambda", "λ") and len(nd) >= 2 and isinstance(nd[1], list):
                    return any(_has_real_box(sub) for sub in nd[2:])
                if hd == "box":
                    return True
                return any(_has_real_box(sub) for sub in nd)
            found_box = False
            while ti < tn:
                if toks[ti] in (")", "]"):
                    ti += 1
                    continue
                if _has_real_box(_parse_n()):
                    found_box = True
                    break
            if found_box:
                global_prod_raw_box_violations.append((fp, "raw-box-ctor"))

    # Global zero non-atomic atomic-box RMW gate across all non-sibling production planes
    global_prod_atomic_box_nonatomic_rmw_violations = []
    for fp, full_code in _c10_code_cache:
        if "atomic-box-set!" not in full_code or "atomic-box-ref" not in full_code:
            continue
        toks = _rx_raw_box_tok.findall(full_code)
        ti, tn = 0, len(toks)
        def _parse_rmw():
            nonlocal ti
            t = toks[ti]
            if t in ("(", "["):
                cl = ")" if t == "(" else "]"
                ti += 1
                xs = []
                while ti < tn and toks[ti] != cl:
                    xs.append(_parse_rmw())
                if ti < tn:
                    ti += 1
                return xs
            ti += 1
            return t
        def _rmw_key(nd):
            if isinstance(nd, str):
                return nd
            if isinstance(nd, list):
                return "(" + " ".join(_rmw_key(x) for x in nd) + ")"
            return ""
        def _has_ref_to(nd, tkey):
            if not isinstance(nd, list) or not nd:
                return False
            if nd[0] == "atomic-box-ref" and len(nd) >= 2 and _rmw_key(nd[1]) == tkey:
                return True
            return any(_has_ref_to(sub, tkey) for sub in nd)
        def _has_direct_rmw(nd):
            if not isinstance(nd, list) or not nd:
                return False
            if nd[0] == "atomic-box-set!" and len(nd) >= 3:
                if _has_ref_to(nd[2], _rmw_key(nd[1])):
                    return True
            return any(_has_direct_rmw(sub) for sub in nd)
        found_rmw = False
        while ti < tn:
            if toks[ti] in (")", "]"):
                ti += 1
                continue
            if _has_direct_rmw(_parse_rmw()):
                found_rmw = True
                break
        if found_rmw:
            global_prod_atomic_box_nonatomic_rmw_violations.append((fp, "nonatomic-atomic-box-rmw"))

    # Global zero direct non-atomic atomic-fxbox RMW + unlocked lexical-dataflow atomic-box RMW gate
    global_prod_atomic_fxbox_direct_rmw_violations = []
    global_prod_unlocked_lexical_atomic_box_rmw_violations = []
    _lock_forms_rmw = {"with-completion-fifo-gate", "with-lock", "with-mutex", "with-clh-lock"}
    for fp, full_code in _c10_code_cache:
        has_fx = ("atomic-fxbox-set!" in full_code and "atomic-fxbox-ref" in full_code)
        has_bx = ("atomic-box-set!" in full_code and "atomic-box-ref" in full_code)
        if not has_fx and not has_bx:
            continue
        toks = _rx_raw_box_tok.findall(full_code)
        ti, tn = 0, len(toks)
        def _parse_c14():
            nonlocal ti
            t = toks[ti]
            if t in ("(", "["):
                cl = ")" if t == "(" else "]"
                ti += 1
                xs = []
                while ti < tn and toks[ti] != cl:
                    xs.append(_parse_c14())
                if ti < tn:
                    ti += 1
                return xs
            ti += 1
            return t
        def _c14_key(nd):
            if isinstance(nd, str):
                return nd
            if isinstance(nd, list):
                return "(" + " ".join(_c14_key(x) for x in nd) + ")"
            return ""
        def _c14_has_direct(nd, ref_op, tkey):
            if not isinstance(nd, list) or not nd:
                return False
            if nd[0] == ref_op and len(nd) >= 2 and _c14_key(nd[1]) == tkey:
                return True
            return any(_c14_has_direct(sub, ref_op, tkey) for sub in nd)
        def _c14_tainted(nd, ref_op, env):
            cells = set()
            if isinstance(nd, str):
                if nd in env:
                    cells.update(env[nd])
                return cells
            if isinstance(nd, list) and nd:
                if nd[0] == ref_op and len(nd) >= 2:
                    cells.add(_c14_key(nd[1]))
                    return cells
                for sub in nd:
                    cells.update(_c14_tainted(sub, ref_op, env))
            return cells
        roots_c14 = []
        while ti < tn:
            if toks[ti] in (")", "]"):
                ti += 1
                continue
            roots_c14.append(_parse_c14())
        if has_fx:
            def _walk_fx(nd):
                if not isinstance(nd, list) or not nd:
                    return False
                if nd[0] == "atomic-fxbox-set!" and len(nd) >= 3:
                    if _c14_has_direct(nd[2], "atomic-fxbox-ref", _c14_key(nd[1])):
                        return True
                return any(_walk_fx(sub) for sub in nd)
            if any(_walk_fx(r) for r in roots_c14):
                global_prod_atomic_fxbox_direct_rmw_violations.append((fp, "nonatomic-atomic-fxbox-rmw"))
        if has_bx:
            found_unl = False
            def _walk_bx_seq(nodes, env, in_lock):
                nonlocal found_unl
                cur_env = dict(env)
                for nd in nodes:
                    if found_unl:
                        return
                    if isinstance(nd, list) and len(nd) >= 3 and nd[0] == "define" and isinstance(nd[1], str):
                        _walk_bx(nd[2], cur_env, in_lock)
                        tc = _c14_tainted(nd[2], "atomic-box-ref", cur_env)
                        if tc:
                            cur_env[nd[1]] = tc
                        else:
                            cur_env.pop(nd[1], None)
                        continue
                    _walk_bx(nd, cur_env, in_lock)
            def _walk_bx(nd, env, in_lock):
                nonlocal found_unl
                if found_unl or not isinstance(nd, list) or not nd:
                    return
                hd = nd[0] if isinstance(nd[0], str) else None
                if hd in _lock_forms_rmw:
                    _walk_bx_seq(nd[1:], env, True)
                    return
                if hd == "atomic-box-set!" and len(nd) >= 3 and not in_lock:
                    tkey = _c14_key(nd[1])
                    if tkey in _c14_tainted(nd[2], "atomic-box-ref", env):
                        found_unl = True
                        return
                if hd in ("let", "let*", "letrec", "letrec*") and len(nd) >= 3:
                    idx = 2 if (isinstance(nd[1], str) and len(nd) >= 4) else 1
                    bnds = nd[idx]
                    nenv = dict(env)
                    if isinstance(bnds, list):
                        for b in bnds:
                            if isinstance(b, list) and len(b) == 2 and isinstance(b[0], str):
                                base = nenv if hd == "let*" else env
                                _walk_bx(b[1], base, in_lock)
                                tc = _c14_tainted(b[1], "atomic-box-ref", base)
                                if tc:
                                    nenv[b[0]] = tc
                                else:
                                    nenv.pop(b[0], None)
                    _walk_bx_seq(nd[idx + 1:], nenv, in_lock)
                    return
                if hd in ("def", "define") and len(nd) >= 3 and isinstance(nd[1], list) and nd[1]:
                    fname = nd[1][0] if isinstance(nd[1][0], str) else ""
                    fn_lock = in_lock or ("locked" in fname)
                    nenv = dict(env)
                    for p in nd[1][1:]:
                        if isinstance(p, str):
                            nenv.pop(p, None)
                    _walk_bx_seq(nd[2:], nenv, fn_lock)
                    return
                if hd == "lambda" and len(nd) >= 3 and isinstance(nd[1], list):
                    nenv = dict(env)
                    for p in nd[1]:
                        if isinstance(p, str):
                            nenv.pop(p, None)
                    _walk_bx_seq(nd[2:], nenv, in_lock)
                    return
                for sub in nd:
                    _walk_bx(sub, env, in_lock)
            _walk_bx_seq(roots_c14, {}, False)
            if found_unl:
                global_prod_unlocked_lexical_atomic_box_rmw_violations.append((fp, "unlocked-lexical-atomic-box-rmw"))

    # Global zero unlocked check-then-set atomic-box TOCTOU + unlocked atomic-fxbox TOCTOU/lexical-RMW gate
    global_prod_unlocked_atomic_box_toctou_violations = []
    global_prod_unlocked_atomic_fxbox_toctou_and_rmw_violations = []
    def _c15_is_lock_head(hd):
        if not isinstance(hd, str):
            return False
        return (("lock" in hd or "fifo-gate" in hd or "mutex" in hd) and
                (hd.startswith("with-") or hd.startswith("%with-") or hd.startswith("call-with-") or hd.endswith("-lock")))
    def _c15_is_locked_fname(fname):
        return ("-locked" in fname or fname.endswith("locked!")) and "unlocked" not in fname
    def _c15_is_lock_node(nd):
        if not isinstance(nd, list) or not nd:
            return False
        hd = nd[0] if isinstance(nd[0], str) else None
        if _c15_is_lock_head(hd):
            return True
        if hd == ".call" and len(nd) >= 3 and isinstance(nd[2], str) and _c15_is_lock_head(nd[2]):
            return True
        return False
    def _c15_key(nd):
        if isinstance(nd, str):
            return nd
        if isinstance(nd, list):
            return "(" + " ".join(_c15_key(x) for x in nd) + ")"
        return ""
    def _c15_tainted(nd, ref_op, env):
        cells = set()
        if isinstance(nd, str):
            if nd in env:
                cells.update(env[nd])
            return cells
        if isinstance(nd, list) and nd:
            if nd[0] == ref_op and len(nd) >= 2:
                cells.add(_c15_key(nd[1]))
                return cells
            for sub in nd:
                cells.update(_c15_tainted(sub, ref_op, env))
        return cells
    def _c15_collect_cas_owned(nd, out_set):
        if isinstance(nd, list) and nd:
            if nd[0] in ("atomic-fxbox-compare-and-swap!", "atomic-box-compare-and-swap!") and len(nd) >= 2:
                out_set.add(_c15_key(nd[1]))
            for sub in nd:
                _c15_collect_cas_owned(sub, out_set)
    def _c15_has_set(nd, targets, set_op, owned):
        if not isinstance(nd, list) or not nd:
            return False
        hd = nd[0] if isinstance(nd[0], str) else None
        if _c15_is_lock_node(nd):
            return False
        if hd in ("if", "when", "unless") and len(nd) >= 3:
            cas_owned = set(owned)
            _c15_collect_cas_owned(nd[1], cas_owned)
            if _c15_has_set(nd[1], targets, set_op, owned):
                return True
            if _c15_has_set(nd[2], targets, set_op, cas_owned):
                return True
            return any(_c15_has_set(br, targets, set_op, owned) for br in nd[3:])
        if hd == set_op and len(nd) >= 3:
            k = _c15_key(nd[1])
            if k in targets and k not in owned:
                return True
        return any(_c15_has_set(sub, targets, set_op, owned) for sub in nd)
    for fp, full_code in _c10_code_cache:
        has_bx = ("atomic-box-set!" in full_code and "atomic-box-ref" in full_code)
        has_fx = ("atomic-fxbox-set!" in full_code and "atomic-fxbox-ref" in full_code)
        if not has_bx and not has_fx:
            continue
        toks = _rx_raw_box_tok.findall(full_code)
        ti, tn = 0, len(toks)
        def _parse_c15():
            nonlocal ti
            t = toks[ti]
            if t in ("(", "["):
                cl = ")" if t == "(" else "]"
                ti += 1
                xs = []
                while ti < tn and toks[ti] != cl:
                    xs.append(_parse_c15())
                if ti < tn:
                    ti += 1
                return xs
            ti += 1
            return t
        roots_c15 = []
        while ti < tn:
            if toks[ti] in (")", "]"):
                ti += 1
                continue
            roots_c15.append(_parse_c15())
        found_bx_toctou = False
        found_fx_toctou_rmw = False
        def _walk_c15_seq(nodes, eb, ef, in_lock, owned):
            ceb, cef = dict(eb), dict(ef)
            for nd in nodes:
                if found_bx_toctou and found_fx_toctou_rmw:
                    return
                if isinstance(nd, list) and len(nd) >= 3 and nd[0] in ("define", "def") and isinstance(nd[1], str):
                    _walk_c15(nd[2], ceb, cef, in_lock, owned)
                    tb = _c15_tainted(nd[2], "atomic-box-ref", ceb)
                    tf = _c15_tainted(nd[2], "atomic-fxbox-ref", cef)
                    if tb:
                        ceb[nd[1]] = tb
                    else:
                        ceb.pop(nd[1], None)
                    if tf:
                        cef[nd[1]] = tf
                    else:
                        cef.pop(nd[1], None)
                    continue
                _walk_c15(nd, ceb, cef, in_lock, owned)
        def _walk_c15(nd, eb, ef, in_lock, owned):
            nonlocal found_bx_toctou, found_fx_toctou_rmw
            if (found_bx_toctou and found_fx_toctou_rmw) or not isinstance(nd, list) or not nd:
                return
            hd = nd[0] if isinstance(nd[0], str) else None
            if _c15_is_lock_node(nd):
                _walk_c15_seq(nd[1:], eb, ef, True, owned)
                return
            if not in_lock and hd in ("when", "unless", "if") and len(nd) >= 3:
                cas_owned = set(owned)
                _c15_collect_cas_owned(nd[1], cas_owned)
                if has_bx and not found_bx_toctou:
                    tb = _c15_tainted(nd[1], "atomic-box-ref", eb) - cas_owned
                    if tb and any(_c15_has_set(br, tb, "atomic-box-set!", cas_owned if bi == 0 else owned) for bi, br in enumerate(nd[2:])):
                        found_bx_toctou = True
                if has_fx and not found_fx_toctou_rmw:
                    tf = _c15_tainted(nd[1], "atomic-fxbox-ref", ef) - cas_owned
                    if tf and any(_c15_has_set(br, tf, "atomic-fxbox-set!", cas_owned if bi == 0 else owned) for bi, br in enumerate(nd[2:])):
                        found_fx_toctou_rmw = True
                _walk_c15(nd[1], eb, ef, in_lock, owned)
                _walk_c15(nd[2], eb, ef, in_lock, cas_owned)
                for br in nd[3:]:
                    _walk_c15(br, eb, ef, in_lock, owned)
                return
            if has_fx and not in_lock and not found_fx_toctou_rmw and hd == "atomic-fxbox-set!" and len(nd) >= 3:
                k = _c15_key(nd[1])
                if k not in owned and k in _c15_tainted(nd[2], "atomic-fxbox-ref", ef):
                    found_fx_toctou_rmw = True
            if hd in ("let", "let*", "letrec", "letrec*") and len(nd) >= 3:
                idx = 2 if (isinstance(nd[1], str) and len(nd) >= 4) else 1
                bnds = nd[idx]
                neb, nef = dict(eb), dict(ef)
                if isinstance(bnds, list):
                    for b in bnds:
                        if isinstance(b, list) and len(b) == 2 and isinstance(b[0], str):
                            bb = neb if hd == "let*" else eb
                            bf = nef if hd == "let*" else ef
                            _walk_c15(b[1], bb, bf, in_lock, owned)
                            tb = _c15_tainted(b[1], "atomic-box-ref", bb)
                            tf = _c15_tainted(b[1], "atomic-fxbox-ref", bf)
                            if tb:
                                neb[b[0]] = tb
                            else:
                                neb.pop(b[0], None)
                            if tf:
                                nef[b[0]] = tf
                            else:
                                nef.pop(b[0], None)
                _walk_c15_seq(nd[idx + 1:], neb, nef, in_lock, owned)
                return
            if hd in ("def", "define") and len(nd) >= 3 and isinstance(nd[1], list) and nd[1]:
                fname = nd[1][0] if isinstance(nd[1][0], str) else ""
                fn_lock = in_lock or _c15_is_locked_fname(fname)
                neb, nef = dict(eb), dict(ef)
                for p in nd[1][1:]:
                    if isinstance(p, str):
                        neb.pop(p, None)
                        nef.pop(p, None)
                _walk_c15_seq(nd[2:], neb, nef, fn_lock, owned)
                return
            if hd == "lambda" and len(nd) >= 3 and isinstance(nd[1], list):
                neb, nef = dict(eb), dict(ef)
                for p in nd[1]:
                    if isinstance(p, str):
                        neb.pop(p, None)
                        nef.pop(p, None)
                _walk_c15_seq(nd[2:], neb, nef, in_lock, owned)
                return
            for sub in nd:
                _walk_c15(sub, eb, ef, in_lock, owned)
        _walk_c15_seq(roots_c15, {}, {}, False, set())
        if found_bx_toctou:
            global_prod_unlocked_atomic_box_toctou_violations.append((fp, "unlocked-atomic-box-toctou"))
        if found_fx_toctou_rmw:
            global_prod_unlocked_atomic_fxbox_toctou_and_rmw_violations.append((fp, "unlocked-atomic-fxbox-toctou-or-rmw"))

    # Global zero unlocked same-function atomic ref-then-set & zero relaxed atomic-box / atomic-fxbox-write gates
    global_prod_unlocked_same_fn_atomic_ref_set_violations = []
    global_prod_relaxed_atomic_box_or_fxbox_write_violations = []
    def _same_fn_is_lock_node(nd):
        if not isinstance(nd, list) or not nd:
            return False
        hd = nd[0] if isinstance(nd[0], str) else None
        if not hd:
            return False
        hl = hd.lstrip("%")
        if hl in ("with-lock", "with-mutex", "with-sync-lock", "with-mtx", "with-completion-fifo-gate",
                  "call-with-completion-fifo-gate", "with-seqlock-write!", "with-seqlock-write-nothrow!",
                  "mesh-with-owned-lock"):
            return True
        if ("with-" in hl) and any(k in hl for k in ("-lock", "-gate", "-mutex", "-mtx")):
            return True
        if hd == ".call" and len(nd) >= 3 and isinstance(nd[2], str) and ("lock" in nd[2] or "gate" in nd[2]):
            return True
        return False
    def _node_has_relaxed_order(nd):
        if isinstance(nd, list) and nd:
            if nd[0] == "memory-order" and len(nd) == 2 and nd[1] == "relaxed":
                return True
            if nd[0] == "quote" and len(nd) == 2 and nd[1] == "relaxed":
                return True
            return any(_node_has_relaxed_order(c) for c in nd)
        return False
    _rx_quoted_relaxed = re.compile(r"\((?:atomic-box-(?:ref|set!|swap!|compare-and-swap!)|atomic-fxbox-(?:set!|swap!|compare-and-swap!))[^)]*'relaxed")
    for fp, full_code in _c10_code_cache:
        if _rx_quoted_relaxed.search(full_code):
            global_prod_relaxed_atomic_box_or_fxbox_write_violations.append((fp, "quoted-relaxed-atomic-op"))
        need_ref_set = (fp != "std/ops/atomic-cell-ops.ss" and
                        (("atomic-box-set!" in full_code and "atomic-box-ref" in full_code) or
                         ("atomic-fxbox-set!" in full_code and "atomic-fxbox-ref" in full_code)))
        need_relaxed = ("relaxed" in full_code and ("atomic-box-" in full_code or "atomic-fxbox-" in full_code))
        if not need_ref_set and not need_relaxed:
            continue
        toks_sf = _rx_raw_box_tok.findall(full_code)
        ti_sf, tn_sf = 0, len(toks_sf)
        def _parse_sf():
            nonlocal ti_sf
            t = toks_sf[ti_sf]
            if t in ("(", "["):
                cl = ")" if t == "(" else "]"
                ti_sf += 1
                xs = []
                while ti_sf < tn_sf and toks_sf[ti_sf] != cl:
                    xs.append(_parse_sf())
                if ti_sf < tn_sf:
                    ti_sf += 1
                return xs
            ti_sf += 1
            return t
        roots_sf = []
        while ti_sf < tn_sf:
            roots_sf.append(_parse_sf())
        found_sf_ref_set = False
        found_sf_relaxed = False
        def _collect_sf_ops(nd, refs, sets):
            if not isinstance(nd, list) or not nd:
                return
            if _same_fn_is_lock_node(nd):
                return
            hd = nd[0] if isinstance(nd[0], str) else None
            if hd in ("atomic-box-ref", "atomic-fxbox-ref") and len(nd) >= 2:
                refs.add((hd, _c15_key(nd[1])))
            elif hd in ("atomic-box-set!", "atomic-fxbox-set!") and len(nd) >= 3:
                sets.append((hd, _c15_key(nd[1]), (hd.replace("-set!", "-ref"), _c15_key(nd[1])) in refs))
            for sub in nd:
                sh = sub[0] if (isinstance(sub, list) and sub and isinstance(sub[0], str)) else None
                if sh in ("def", "define", "lambda", "case-lambda") and hd not in ("let", "let*", "letrec", "letrec*"):
                    continue
                _collect_sf_ops(sub, refs, sets)
        def _walk_sf_relaxed(nd):
            nonlocal found_sf_relaxed
            if not isinstance(nd, list) or not nd:
                return
            hd = nd[0] if isinstance(nd[0], str) else None
            if hd in ("atomic-box-ref", "atomic-box-set!", "atomic-box-swap!", "atomic-box-compare-and-swap!",
                      "atomic-fxbox-set!", "atomic-fxbox-swap!", "atomic-fxbox-compare-and-swap!") and _node_has_relaxed_order(nd):
                found_sf_relaxed = True
            for sub in nd:
                _walk_sf_relaxed(sub)
        def _walk_sf(nd):
            nonlocal found_sf_ref_set, found_sf_relaxed
            if not isinstance(nd, list) or not nd:
                return
            hd = nd[0] if isinstance(nd[0], str) else None
            if hd in ("atomic-box-ref", "atomic-box-set!", "atomic-box-swap!", "atomic-box-compare-and-swap!",
                      "atomic-fxbox-set!", "atomic-fxbox-swap!", "atomic-fxbox-compare-and-swap!") and _node_has_relaxed_order(nd):
                found_sf_relaxed = True
            if _same_fn_is_lock_node(nd):
                if need_relaxed:
                    for sub in nd:
                        _walk_sf_relaxed(sub)
                return
            if need_ref_set and hd in ("def", "define", "lambda", "case-lambda"):
                fname = ""
                if hd in ("def", "define") and len(nd) >= 2:
                    if isinstance(nd[1], str):
                        fname = nd[1]
                    elif isinstance(nd[1], list) and nd[1] and isinstance(nd[1][0], str):
                        fname = nd[1][0]
                if not _c15_is_locked_fname(fname):
                    refs, sets = set(), []
                    for body in nd[2:]:
                        _collect_sf_ops(body, refs, sets)
                    if any(seen_ref for _, _, seen_ref in sets):
                        found_sf_ref_set = True
            for sub in nd:
                _walk_sf(sub)
        for root_nd in roots_sf:
            _walk_sf(root_nd)
        if found_sf_ref_set:
            global_prod_unlocked_same_fn_atomic_ref_set_violations.append((fp, "unlocked-same-fn-atomic-ref-set"))
        if found_sf_relaxed:
            global_prod_relaxed_atomic_box_or_fxbox_write_violations.append((fp, "relaxed-atomic-box-or-fxbox-write"))

    # Global zero ARM64 seqlock missing memory fence violations across all production planes
    global_prod_seqlock_missing_memory_fence_violations = []
    _rx_seq_odd_write = re.compile(r"\(atomic-fxbox-set!\s+(\S+)\s+(?:\((?:##)?fx\+\s+\S+\s+1\)|odd-v\b|odd\b)")
    _rx_seq_even_write = re.compile(r"\(atomic-fxbox-set!\s+(\S+)\s+(?:\((?:##)?fx\+\s+\S+\s+2\)|even-v\b|inv-v\b|\(seqlock-next-even)")
    _rx_seq_close_read = re.compile(
        r"\((?:s2|v2|%v1|seq2)\s+\(atomic-fxbox-ref\b"
        r"|\((?:##)?fx=\s+(?:s1|v0|v1|seq0|seq1)\s+\(atomic-fxbox-ref\b"
        r"|\((?:##)?fx=\s+\(atomic-fxbox-ref[^)]+\)\s+(?:s1|v0|v1|seq0|seq1)\b"
    )
    for fp, full_code in _c10_code_cache:
        if "atomic-fxbox-" not in full_code:
            continue
        even_seq_boxes = set(_rx_seq_even_write.findall(full_code))
        has_seqlock_domain = (
            bool(even_seq_boxes)
            or "with-seqlock-read" in full_code
            or "seqlock" in full_code.lower()
        )
        if not has_seqlock_domain:
            continue
        clines = full_code.splitlines()
        # 1. Every seqlock writer odd-enter `atomic-fxbox-set!` on a seqlock box must carry explicit release + release fence
        if even_seq_boxes:
            for idx_l, ln_txt in enumerate(clines):
                m_odd = _rx_seq_odd_write.search(ln_txt)
                if m_odd and m_odd.group(1) in even_seq_boxes:
                    nxt_win = "\n".join(clines[idx_l + 1:min(len(clines), idx_l + 4)])
                    if "(memory-order release)" not in ln_txt or "(atomic-fence (memory-order release))" not in nxt_win:
                        global_prod_seqlock_missing_memory_fence_violations.append((fp, f"writer-odd-fence-L{idx_l + 1}"))
        # 2. Every seqlock reader closing load must carry explicit acquire + preceding acquire fence
        for idx_l, ln_txt in enumerate(clines):
            if _rx_seq_close_read.search(ln_txt):
                prev_win = "\n".join(clines[max(0, idx_l - 4):idx_l])
                wide_prev = "\n".join(clines[max(0, idx_l - 22):idx_l])
                has_close_fence = "(atomic-fence (memory-order acquire))" in prev_win
                is_secondary_recheck = (
                    "(fx= s1 s2)" in wide_prev
                    and "(atomic-fence (memory-order acquire))" in wide_prev
                )
                if not has_close_fence and not is_secondary_recheck:
                    global_prod_seqlock_missing_memory_fence_violations.append((fp, f"reader-acquire-fence-L{idx_l + 1}"))
                if "(memory-order acquire)" not in ln_txt:
                    global_prod_seqlock_missing_memory_fence_violations.append((fp, f"reader-close-order-L{idx_l + 1}"))
                # Reject parallel `(let ((payload ...) (s2 (atomic-fxbox-ref ...))) ...)` where no fence sits immediately before `s2`/`v2`
                imm_prev = clines[idx_l - 1] if idx_l > 0 else ""
                if (re.search(r"\(let\s+\(\(", imm_prev)
                        and "(let*" not in imm_prev
                        and "(atomic-fence (memory-order acquire))" not in imm_prev
                        and re.search(r"^\s*\((?:s2|v2)\s+\(atomic-fxbox-ref", ln_txt)):
                    global_prod_seqlock_missing_memory_fence_violations.append((fp, f"reader-parallel-let-L{idx_l + 1}"))

    # Zero-allowlist global AST hard gate: unlocked top-level mutated hash/Gambit tables,
    # unlocked shared Gambit `table-set!` on object slots, stale `(.@ gw stats)` writes,
    # and unlocked shared telemetry/stats vector RMWs across all production planes.
    global_prod_unlocked_shared_table_or_stats_rmw_violations = []
    _shared_tbl_gate_toks = (
        "with-completion-fifo-gate",
        "call-with-completion-fifo-gate",
        "with-fifo-gate",
        "with-io-lock",
        "%with-",
        "-locked!",
        "-locked ",
    )
    _tl_mut_re = re.compile(
        r"\((table-set!|hash-put!|hash-remove!|hash-clear!|hash-update!)\s+(\*[a-zA-Z0-9_%!?.:<>=+/-]+\*|%[a-zA-Z0-9_%!?.:<>=+/-]+)\b"
    )
    _obj_table_set_re = re.compile(r"\(table-set!\s+\(\.@\s+")
    _stats_vec_rmw_re = re.compile(
        r"\(vector-set!\s+(\(\.@\s+\S+\s+stats(?:-vec)?\)|[a-zA-Z0-9_%*!?.:<>=+/-]+)\s+\S+\s+\((?:##)?(?:fx)?\+\s+\(vector-ref\s+\1\b"
    )
    _stats_bind_re = re.compile(r"\(\s*([a-zA-Z0-9_%*!?.:<>=+/-]+)\s+\(\.@\s+[^\)]*\bstats(?:-vec)?\)\s*\)")
    for fp, raw_txt in _c10_code_cache:
        clines = raw_txt.splitlines()
        stats_vars = set(_stats_bind_re.findall("\n".join(clines)))
        for idx_l, ln_txt in enumerate(clines):
            if "(.@ gw stats)" in ln_txt:
                global_prod_unlocked_shared_table_or_stats_rmw_violations.append((fp, f"stale-gw-stats-L{idx_l + 1}"))
            ctx_window = "\n".join(clines[max(0, idx_l - 38):idx_l + 1])
            has_enclosing_gate = any(tok in ctx_window for tok in _shared_tbl_gate_toks)
            m_tl = _tl_mut_re.search(ln_txt)
            if m_tl and not has_enclosing_gate:
                global_prod_unlocked_shared_table_or_stats_rmw_violations.append(
                    (fp, f"unlocked-global-table-{m_tl.group(2)}-L{idx_l + 1}")
                )
            if _obj_table_set_re.search(ln_txt) and not has_enclosing_gate:
                global_prod_unlocked_shared_table_or_stats_rmw_violations.append(
                    (fp, f"unlocked-slot-table-set-L{idx_l + 1}")
                )
            m_rmw = _stats_vec_rmw_re.search(ln_txt)
            if m_rmw:
                tgt_v = m_rmw.group(1)
                if tgt_v.startswith("(.@") or tgt_v in stats_vars:
                    global_prod_unlocked_shared_table_or_stats_rmw_violations.append(
                        (fp, f"unlocked-stats-vec-rmw-{tgt_v}-L{idx_l + 1}")
                    )

    # Zero-allowlist hard gate banning raw `'relaxed` atomic memory-order symbols
    # and unlocked struct mutations on mixed-atomic shared controllers/caches across
    # all production planes.
    global_prod_mixed_atomic_struct_and_raw_relaxed_violations = []
    _raw_relaxed_sym_re = re.compile(r"'\s*relaxed\b")
    _mixed_atomic_set_re = re.compile(
        r"\(set!\s+\((clos-gen-cache-fast-fn|device-slab-(?:cursor|live-slices|retired-bytes|reclaimed\?|slice-live\?)|sparse-expert-(?:controller|slot)-[a-z0-9_?+-]+|decision-head-prefix-cache-[a-z0-9_?+-]+|jacobi-lookahead-planner-sub-ms-slot-opt|byzantine-capsule-mesh-node-(?:forgeries-slashed|honest-tie-reanchors)|single-machine-residency-binding-[a-z0-9_?+-]+)\b"
    )
    for fp, raw_txt in _c10_code_cache:
        clines = raw_txt.splitlines()
        for idx_l, ln_txt in enumerate(clines):
            if _raw_relaxed_sym_re.search(ln_txt):
                global_prod_mixed_atomic_struct_and_raw_relaxed_violations.append(
                    (fp, f"raw-relaxed-symbol-L{idx_l + 1}")
                )
            m_mas = _mixed_atomic_set_re.search(ln_txt)
            if m_mas:
                ctx_window = "\n".join(clines[max(0, idx_l - 65):idx_l + 1])
                has_enclosing_gate = any(tok in ctx_window for tok in _shared_tbl_gate_toks)
                if not has_enclosing_gate:
                    global_prod_mixed_atomic_struct_and_raw_relaxed_violations.append(
                        (fp, f"unlocked-mixed-atomic-set-{m_mas.group(1)}-L{idx_l + 1}")
                    )

    print(
        f"[7]  GLOBAL_DAG_PKGS={len(pkgs)} GLOBAL_SCC={len(sccs)} OVER_800_LOC={len(over_800)} "
        f"STD_IMPORTS_HIGHER={len(std_imports_higher)} "
        f"COMPILER_IMPORTS_HIGHER={len(compiler_imports_higher)} "
        f"PROFILES_IMPORTS_HIGHER={len(profiles_imports_higher)} "
        f"KERNEL_IMPORTS_HIGHER={len(kernel_imports_higher)} "
        f"TEMPORAL_CAUSALITY_IMPORTS_RUNTIME={len(temporal_causality_imports_runtime)} "
        f"EVIDENCE_IMPORTS_RUNTIME={len(evidence_imports_runtime)} "
        f"EVOLUTION_IMPORTS_RUNTIME={len(evolution_imports_runtime)} "
        f"LINEAGE_IMPORTS_RUNTIME={len(lineage_imports_runtime)} "
        f"REASONING_IMPORTS_RUNTIME={len(reasoning_imports_runtime)} "
        f"REASONING_IMPORTS_MTL_GRAPH={len(reasoning_imports_mtl_graph)} "
        f"MODELS_SPEC_IMPORTS_HIGHER={len(models_spec_imports_higher)} "
        f"NON_SERVER_IMPORTS_SERVER={len(non_server_imports_server)} "
        f"CROSS_PKG_REL_IMPORTS={len(cross_pkg_rel_imports)} "
        f"YUANXU_REQUIRES_INVALID={len(yuanxu_requires_invalid)} "
        f"BUILD_SPEC_FILES={build_spec_files_checked} "
        f"BUILD_SPEC_INTEGRITY_VIOLATIONS={len(build_spec_integrity_violations)} "
        f"BUILD_SPEC_UNLISTED_MODULES={len(build_spec_unlisted_modules)} "
        f"PKG_MISSING_BUILD_SS={len(pkg_missing_build_ss)} "
        f"BARE_STRING_CONTAINS={len(bare_string_contains)} "
        f"RAW_FFI_IMPORTS_OUTSIDE_ADAPTER={len(raw_ffi_imports_outside_adapter)} "
        f"RAW_OS_PROCESS_SPAWNS_OUTSIDE_PORT={len(raw_os_proc_spawns_outside_port)} "
        f"RAW_PHYSICAL_CLOCK_OUTSIDE_PORT={len(raw_clock_outside_port)} "
        f"RAW_FILE_IO_OUTSIDE_PORT={len(raw_file_io_outside_port)} "
        f"RAW_NET_IO_OUTSIDE_PORT={len(raw_net_io_outside_port)} "
        f"RAW_OS_PID_OUTSIDE_PORT={len(raw_os_pid_outside_port)} "
        f"RAW_OS_SIGNAL_OUTSIDE_PORT={len(raw_os_signal_outside_port)} "
        f"RAW_VM_PROC_COUNT_OUTSIDE_PORT={len(raw_vm_proc_count_outside_port)} "
        f"RAW_SYSTEM_TYPE_OUTSIDE_PORT={len(raw_system_type_outside_port)} "
        f"RAW_CURRENT_DIR_OUTSIDE_PORT={len(raw_current_dir_outside_port)} "
        f"RAW_STD_OS_IMPORTS_OUTSIDE_PORT={len(raw_std_os_imports_outside_port)} "
        f"RAW_COMMAND_LINE_OUTSIDE_PORT={len(raw_command_line_outside_port)} "
        f"RAW_PROCESS_EXIT_OUTSIDE_PORT={len(raw_process_exit_outside_port)} "
        f"RAW_COND_EXPAND_OS_OUTSIDE_PORT={len(raw_cond_expand_os_outside_port)} "
        f"RAW_STD_NET_HTTP_SERVER_OUTSIDE_PORT={len(raw_http_server_outside_port)} "
        f"RAW_STD_NET_HTTP_CLIENT_OUTSIDE_PORT={len(raw_http_client_outside_port)} "
        f"RAW_OS_ENTROPY_OUTSIDE_PORT={len(raw_os_entropy_outside_port)} "
        f"RAW_FILE_INFO_ACCESSORS_OUTSIDE_PORT={len(raw_file_info_accessors_outside_port)} "
        f"RAW_STD_MISC_PORTS_OUTSIDE_PORT={len(raw_misc_ports_outside_port)} "
        f"RAW_PHYSICAL_CONSOLE_PORT_OUTSIDE_PORT={len(raw_console_port_outside_port)} "
        f"RAW_BARE_STDIO_OUTSIDE_PORT={len(raw_bare_stdio_outside_port)} "
        f"RAW_STD_NET_ANY_OUTSIDE_PORT={len(raw_std_net_any_outside_port)} "
        f"RAW_STD_CRYPTO_ANY_OUTSIDE_PORT={len(raw_std_crypto_any_outside_port)} "
        f"RAW_STD_ENSEMBLE_ANY_OUTSIDE_PORT={len(raw_std_ensemble_any_outside_port)} "
        f"RAW_STD_IO_PHYSICAL_OPEN_OUTSIDE_PORT={len(raw_std_io_phys_open_outside_port)} "
        f"RAW_PATH_EXPAND_OR_NORMALIZE_OUTSIDE_PORT={len(raw_path_expand_norm_outside_port)} "
        f"RAW_HARDCODED_OS_BIN_PATH_OUTSIDE_PORT={len(raw_hardcoded_os_bin_path_outside_port)} "
        f"RAW_GAMBIT_VM_INTRINSIC_OUTSIDE_PORT={len(raw_vm_intrinsic_outside_port)} "
        f"RAW_ENV_MUTATION_OUTSIDE_PORT={len(raw_env_mutation_outside_port)} "
        f"RAW_PROCESS_HANDLE_OPS_OUTSIDE_PORT={len(raw_proc_handle_ops_outside_port)} "
        f"RAW_FILE_TIME_MUTATION_OUTSIDE_PORT={len(raw_file_time_mut_outside_port)} "
        f"RAW_THREAD_PRIORITY_OUTSIDE_PORT={len(raw_thread_prio_outside_port)} "
        f"NON_RUNTIME_IMPORTS_SUBSTRATE_BRIDGE={len(non_runtime_imports_substrate_bridge)} "
        f"RAW_HARDCODED_OS_PREFIX_PATH_OUTSIDE_PORT={len(raw_hardcoded_os_prefix_path_outside_port)} "
        f"NON_SUBSTRATE_IMPORTS_HOST_OS_PROBE={len(non_substrate_imports_host_os_probe)} "
        f"NON_SUBSTRATE_IMPORTS_SUBSTRATE_ISA_BRIDGE={len(non_substrate_imports_substrate_isa_bridge)} "
        f"NON_SUBSTRATE_IMPORTS_DECOUPLED_SUBSTRATE_MODULES={len(non_substrate_imports_decoupled_substrate_modules)} "
        f"NON_SUBSTRATE_IMPORTS_NON_ADAPTER_SUBSTRATE_BRIDGE={len(non_substrate_imports_non_adapter_substrate_bridge)} "
        f"SUBSTRATE_BRIDGE_ALLOWLIST_VIOLATION={len(substrate_bridge_allowlist_violations)} "
        f"RAW_PROCESSOR_ID_OUTSIDE_PORT={len(raw_processor_id_outside_port)} "
        f"REPO_EXCISED_SUBSTRATE_SHIM_REFS={len(repo_excised_substrate_shim_refs)} "
        f"RAW_THREAD_LIFECYCLE_OUTSIDE_PORT={len(raw_thread_lifecycle_outside_port)} "
        f"RAW_SOCKET_HANDLE_IO_OUTSIDE_PORT={len(raw_socket_handle_io_outside_port)} "
        f"RAW_VM_OBJECT_HASH_OUTSIDE_PORT={len(raw_vm_object_hash_outside_port)} "
        f"BLIND_GPU_ADAPTER_CALLER_ALLOWLIST_VIOLATION={len(blind_gpu_adapter_caller_violations)} "
        f"RAW_STD_IO_IMPORT_OUTSIDE_PORT={len(raw_std_io_import_outside_port)} "
        f"RAW_PORT_LIFECYCLE_AND_SUBU8_OUTSIDE_PORT={len(raw_port_lifecycle_subu8_outside_port)} "
        f"HARDCODED_CACHE_BUILD_PATH_OUTSIDE_PORT={len(hardcoded_cache_build_path_outside_port)} "
        f"HARDCODED_LOOPBACK_ADDR_OUTSIDE_PORT={len(hardcoded_loopback_addr_outside_port)} "
        f"HARDCODED_TOOLCHAIN_BIN_OUTSIDE_PORT={len(hardcoded_toolchain_bin_outside_port)} "
        f"DUAL_WRITE_LEGACY_SHADOW_STATE={len(dual_write_legacy_shadow_state)} "
        f"SERVING_BOUNDARY_LEGACY_SHACKLES={len(serving_boundary_legacy_shackles)} "
        f"WIRE_LEASE_CLOS_EPOCH_LEGACY_SHACKLES={len(wire_lease_clos_epoch_legacy_shackles)} "
        f"SLAB_LIFECYCLE_GOSSIP_ABDUCTION_LEGACY_SHACKLES={len(slab_lifecycle_gossip_abduction_legacy_shackles)} "
        f"ATOMIC_LIFECYCLE_CLUSTER_TIMELINE_LEGACY_SHACKLES={len(atomic_lifecycle_cluster_timeline_legacy_shackles)} "
        f"SINGLE_AUTHORITY_EMMU_INLINE_COUNTER_TRACK_SHACKLES={len(single_authority_emmu_inline_counter_track_shackles)} "
        f"DEVICE_AGNOSTIC_DECODE_ACTUATOR_JACOBI_TELEMETRY_SHACKLES={len(device_agnostic_decode_actuator_jacobi_telemetry_shackles)} "
        f"DISJOINT_CASCADE_SLAB_ZERO_ALLOC_PROPOSAL_TRUTHFUL_CONTAINMENT_SHACKLES={len(disjoint_cascade_slab_zero_alloc_proposal_truthful_containment_shackles)} "
        f"EAGER_CAPABILITY_MATERIALIZATION_AND_DIRECT_REPLY_FAULT_ISOLATION_VIOLATIONS={len(eager_cap_materialization_and_reply_fault_isolation_violations)} "
        f"TRANSITIVE_REGISTRY_MATERIALIZATION_AND_REGIME_LOAD_FAULT_VIOLATIONS={len(transitive_registry_mat_and_regime_load_fault_violations)} "
        f"ACTOR_CONTROL_PLANE_FAULT_ACCOUNTING_AND_MATERIALIZATION_VIOLATIONS={len(actor_ctrl_fault_acct_and_mat_violations)} "
        f"CONCURRENCY_LANE_FAULT_ACCOUNTING_AND_ATOMIC_RPC_VIOLATIONS={len(concurrency_lane_fault_and_atomic_rpc_violations)} "
        f"CONCURRENCY_POOL_ACTOR_TEARDOWN_AND_ATOMIC_STATE_VIOLATIONS={len(concurrency_pool_actor_teardown_and_atomic_state_violations)} "
        f"HTTP_AND_SCHEDULER_PLANE_FAULT_ACCOUNTING_AND_ATOMIC_STATE_VIOLATIONS={len(http_and_scheduler_plane_violations)} "
        f"RESIDENCY_TRANSPORT_MESH_AND_CADENCE_FAULT_SAFETY_VIOLATIONS={len(residency_transport_mesh_cadence_violations)} "
        f"RESIDENCY_STORAGE_SESSION_AND_ACTOR_FAULT_SAFETY_VIOLATIONS={len(residency_storage_session_actor_violations)} "
        f"GLOBAL_PROD_SILENT_VOID_CATCHES_AND_ATOMIC_HANDOFF_VIOLATIONS={len(global_prod_silent_void_and_atomic_handoff_violations)} "
        f"GLOBAL_PROD_SILENT_EXCEPTION_CATCHERS_AND_CROSS_THREAD_BOX_VIOLATIONS={len(global_prod_silent_exc_and_cross_thread_box_violations)} "
        f"GLOBAL_PROD_RUNTIME_SILENT_FALLBACK_CATCH_VIOLATIONS={len(global_prod_runtime_silent_fallback_catch_violations)} "
        f"GLOBAL_PROD_UNIVERSAL_EXCEPTION_ACCOUNTING_AND_ZERO_CAPABILITY_PROBE_VIOLATIONS={len(global_prod_universal_exc_and_direct_cap_violations)} "
        f"GLOBAL_PROD_DEFSTRUCT_ATOMIC_CELL_AND_SERVING_FIFO_VIOLATIONS={len(global_prod_defstruct_atomic_and_fifo_violations)} "
        f"GLOBAL_PROD_POO_SLOT_ATOMIC_CELL_VIOLATIONS={len(global_prod_poo_slot_atomic_cell_violations)} "
        f"GLOBAL_PROD_RAW_BOX_VIOLATIONS={len(global_prod_raw_box_violations)} "
        f"GLOBAL_PROD_ATOMIC_BOX_NONATOMIC_RMW_VIOLATIONS={len(global_prod_atomic_box_nonatomic_rmw_violations)} "
        f"GLOBAL_PROD_ATOMIC_FXBOX_DIRECT_RMW_VIOLATIONS={len(global_prod_atomic_fxbox_direct_rmw_violations)} "
        f"GLOBAL_PROD_UNLOCKED_LEXICAL_ATOMIC_BOX_RMW_VIOLATIONS={len(global_prod_unlocked_lexical_atomic_box_rmw_violations)} "
        f"GLOBAL_PROD_UNLOCKED_ATOMIC_BOX_TOCTOU_VIOLATIONS={len(global_prod_unlocked_atomic_box_toctou_violations)} "
        f"GLOBAL_PROD_UNLOCKED_ATOMIC_FXBOX_TOCTOU_AND_RMW_VIOLATIONS={len(global_prod_unlocked_atomic_fxbox_toctou_and_rmw_violations)} "
        f"GLOBAL_PROD_UNLOCKED_SAME_FN_ATOMIC_REF_SET_VIOLATIONS={len(global_prod_unlocked_same_fn_atomic_ref_set_violations)} "
        f"GLOBAL_PROD_RELAXED_ATOMIC_BOX_OR_FXBOX_WRITE_VIOLATIONS={len(global_prod_relaxed_atomic_box_or_fxbox_write_violations)} "
        f"GLOBAL_PROD_SEQLOCK_MISSING_MEMORY_FENCE_VIOLATIONS={len(global_prod_seqlock_missing_memory_fence_violations)} "
        f"GLOBAL_PROD_UNLOCKED_SHARED_TABLE_OR_STATS_RMW_VIOLATIONS={len(global_prod_unlocked_shared_table_or_stats_rmw_violations)} "
        f"GLOBAL_PROD_MIXED_ATOMIC_STRUCT_AND_RAW_RELAXED_VIOLATIONS={len(global_prod_mixed_atomic_struct_and_raw_relaxed_violations)} "
        f"ENTROPY_DECODE_LEGACY_SHACKLES={len(entropy_decode_legacy_shackles)} "
        f"OBSOLETE_SIDECAR_REFS={len(obsolete_sidecar_refs)}"
    )
    # [12] Module Feature Scope / Core Classification & POO Contract Governance Hard Gates
    feat_stray_ss_files = []
    feat_missing_triad = []
    feat_bad_interface_schema = []
    feat_weak_types_contract = []
    core_pkg_missing_triad = []
    std_workload_namespace_violations = []
    poo_record_any_violations = []
    poo_unsealed_contract_violations = []

    _LEGACY_SIBLING_FEAT_IFACE_ALLOWLIST = {
        "runtime/epistemic-collapse/features/bitplane-fastweight/interface.ss",
        "runtime/epistemic-collapse/features/epistemic-annihilation-plane/interface.ss",
        "runtime/epistemic-collapse/features/mcone-hole-mop/interface.ss",
        "runtime/epistemic-collapse/features/serving-regime-mop/interface.ss",
        "runtime/epistemic-collapse/features/structural-cone-spec/interface.ss",
        "runtime/residency/features/memory-floor-guard/interface.ss",
        "runtime/residency/features/sparse-expert-residency/interface.ss",
        "runtime/wavefront/features/device-slab/interface.ss",
        "reasoning/temporal-causality/features/declarative-operator/interface.ss",
    }
    _LEGACY_CORE_TRIAD_ALLOWLIST = {
        "compiler/abi",
        "compiler/program-ir",
        "models/mtl-graph",
        "models/oracles",
        "reasoning/decision-head",
    }
    _LEGACY_STD_WORKLOAD_ALLOWLIST = {
        "std/algorithms/chat-context-prefill-policy.ss",
        "std/algorithms/chat-ics-kv-memory-policy.ss",
        "std/algorithms/chat-turn-lifecycle-policy.ss",
    }
    _rx_std_workload_name = re.compile(
        r"(?:^|[-/])(chat|qwen|gemma|llama|deepseek|mistral|claude|gpt|openai|anthropic)(?:[-.]|$)"
    )
    _rx_poo_contract_def = re.compile(r"\(\.def\s+\(?\s*([A-Za-z0-9_-]*Contract\.)")

    for _d in TOP_DIRS:
        if not os.path.isdir(_d):
            continue
        for _pkg in sorted(os.listdir(_d)):
            _pdir = os.path.join(_d, _pkg)
            if not os.path.isdir(_pdir):
                continue
            _pkg_key = f"{_d}/{_pkg}"
            _top_ss = [f for f in os.listdir(_pdir) if f.endswith(".ss") and f != "build.ss"]
            _fdir = os.path.join(_pdir, "features")
            if (_top_ss or os.path.isdir(_fdir)) and _pkg_key not in _LEGACY_CORE_TRIAD_ALLOWLIST:
                _miss_core = [r for r in ("interface.ss", "types.ss", "objects.ss") if r not in _top_ss]
                if _miss_core:
                    core_pkg_missing_triad.append((_pkg_key, _miss_core))
            if os.path.isdir(_fdir):
                for _entry in sorted(os.listdir(_fdir)):
                    _ep = os.path.join(_fdir, _entry)
                    if os.path.isfile(_ep) and _entry.endswith(".ss"):
                        feat_stray_ss_files.append(_ep)
                    elif os.path.isdir(_ep):
                        _fss = {f for f in os.listdir(_ep) if f.endswith(".ss")}
                        _miss_t = [r for r in ("interface.ss", "types.ss", "objects.ss") if r not in _fss]
                        if _miss_t:
                            feat_missing_triad.append((_ep, _miss_t))
                        _ip = os.path.join(_ep, "interface.ss")
                        if os.path.isfile(_ip) and _ip not in _LEGACY_SIBLING_FEAT_IFACE_ALLOWLIST:
                            _itxt = open(_ip, encoding="utf-8", errors="replace").read()
                            _miss_slots = [
                                k for k in ("(.def Feature", "requires:", "implied-modules:", "refine:", "contract:")
                                if k not in _itxt
                            ]
                            if _miss_slots:
                                feat_bad_interface_schema.append((_ip, _miss_slots))
                        _tp = os.path.join(_ep, "types.ss")
                        if os.path.isfile(_tp):
                            _ttxt = open(_tp, encoding="utf-8", errors="replace").read()
                            if not any(
                                tok in _ttxt
                                for tok in ("make-feature-scope-contract", "Record", "define-type", "(.def ", "FeatureContract", "ScopeType")
                            ):
                                feat_weak_types_contract.append(_tp)
        for _root, _, _files in os.walk(_d):
            for _f in sorted(_files):
                if not _f.endswith(".ss") or _f == "build.ss":
                    continue
                _p = os.path.join(_root, _f)
                if _d == "std" and _rx_std_workload_name.search(_f) and _p not in _LEGACY_STD_WORKLOAD_ALLOWLIST:
                    std_workload_namespace_violations.append(_p)
                _txt = open(_p, encoding="utf-8", errors="replace").read()
                if "Record" in _txt or "Function." in _txt:
                    for _ln, _line in enumerate(_txt.splitlines(), 1):
                        if not _line.lstrip().startswith(";") and "[Any]" in _line:
                            poo_record_any_violations.append((_p, _ln))
                for _cm in _rx_poo_contract_def.finditer(_txt):
                    if "force-object" not in _txt:
                        poo_unsealed_contract_violations.append((_p, _cm.group(1)))

    print(
        f"[11] LEGACY_FRAMING={legacy_hits} SMP_NAMING={smp_hits} "
        f"MILESTONE_CODE={milestone_code_hits} MILESTONE_COMMENTS={milestone_comment_hits} "
        f"STALE_MUTEX_COMMENTS={stale_mutex_comment_hits} DIGIT_FILENAMES={len(digit_filenames)} "
        f"PROD_LIVE_NATIVE_FILENAMES={len(live_native_prod_filenames)} "
        f"PROD_REDUNDANT_LIVE_NATIVE_DEFS={len(redundant_live_native_defs)}"
    )
    print(
        f"[12] FEATURE_STRAY_SS={len(feat_stray_ss_files)} "
        f"FEATURE_MISSING_TRIAD={len(feat_missing_triad)} "
        f"FEATURE_BAD_INTERFACE_SCHEMA={len(feat_bad_interface_schema)} "
        f"FEATURE_WEAK_TYPES_CONTRACT={len(feat_weak_types_contract)} "
        f"CORE_PKG_MISSING_TRIAD={len(core_pkg_missing_triad)} "
        f"STD_WORKLOAD_NAMESPACE={len(std_workload_namespace_violations)} "
        f"POO_RECORD_ANY={len(poo_record_any_violations)} "
        f"POO_UNSEALED_CONTRACTS={len(poo_unsealed_contract_violations)}"
    )

    hard_failures = []
    if sleep_hits:
        hard_failures.append(f"THREAD_SLEEP_HITS={len(sleep_hits)}")
    if lean_sorry:
        hard_failures.append(f"LEAN_SORRY={lean_sorry}")
    if lean_over_800:
        hard_failures.append(f"LEAN_OVER_800_LOC={lean_over_800}")
    if quint_over_800:
        hard_failures.append(f"QUINT_OVER_800_LOC={quint_over_800}")
    if proof_aux_over_800:
        hard_failures.append(f"PROOF_AUX_OVER_800_LOC={proof_aux_over_800}")
    if host_path_hits:
        hard_failures.append(f"HARDCODED_HOST_PATHS={len(host_path_hits)}")
    if getenv_non_boundary:
        hard_failures.append(f"GETENV_NON_BOUNDARY={getenv_non_boundary}")
    if silent_non_probe:
        hard_failures.append(f"SILENT_NON_PROBE_CATCHES={silent_non_probe[:10]}")
    if mutex_hits or mutex_guard_imports:
        hard_failures.append(f"RAW_MUTEX={len(mutex_hits)}/{mutex_guard_imports}")
    if top_level_raw_box_globals:
        hard_failures.append(f"TOP_LEVEL_RAW_BOX_GLOBALS={top_level_raw_box_globals[:10]}")
    if top_level_mutated_globals:
        hard_failures.append(f"TOP_LEVEL_MUTATED_GLOBALS={top_level_mutated_globals[:10]}")
    if unsynchronized_top_level_hash_tables:
        hard_failures.append(
            f"UNSYNCHRONIZED_TOP_LEVEL_HASH_TABLES={unsynchronized_top_level_hash_tables[:10]}"
        )
    if top_level_spinlock_globals:
        hard_failures.append(
            f"TOP_LEVEL_SPINLOCK_GLOBALS={top_level_spinlock_globals[:10]}"
        )
    if kernel_profiles_spinlock_hits:
        hard_failures.append(
            f"CORE_PLANES_SPINLOCK_HITS={kernel_profiles_spinlock_hits[:10]}"
        )
    if runtime_spinlock_hits:
        hard_failures.append(f"RUNTIME_SPINLOCK_HITS={runtime_spinlock_hits[:10]}")
    if global_spinlock_hits:
        hard_failures.append(f"GLOBAL_SPINLOCK_HITS={global_spinlock_hits[:10]}")
    if raw_bool_cas_bugs:
        hard_failures.append(f"RAW_BOOL_CAS_BUGS={raw_bool_cas_bugs[:10]}")
    if sccs:
        hard_failures.append(f"GLOBAL_SCC={sccs}")
    if over_800:
        hard_failures.append(f"OVER_800_LOC={over_800}")
    if std_imports_higher:
        hard_failures.append(f"STD_IMPORTS_HIGHER={std_imports_higher[:10]}")
    if compiler_imports_higher:
        hard_failures.append(f"COMPILER_IMPORTS_HIGHER={compiler_imports_higher[:10]}")
    if profiles_imports_higher:
        hard_failures.append(f"PROFILES_IMPORTS_HIGHER={profiles_imports_higher[:10]}")
    if kernel_imports_higher:
        hard_failures.append(f"KERNEL_IMPORTS_HIGHER={kernel_imports_higher[:10]}")
    if temporal_causality_imports_runtime:
        hard_failures.append(
            f"TEMPORAL_CAUSALITY_IMPORTS_RUNTIME={temporal_causality_imports_runtime[:10]}"
        )
    if evidence_imports_runtime:
        hard_failures.append(
            f"EVIDENCE_IMPORTS_RUNTIME={evidence_imports_runtime[:10]}"
        )
    if evolution_imports_runtime:
        hard_failures.append(
            f"EVOLUTION_IMPORTS_RUNTIME={evolution_imports_runtime[:10]}"
        )
    if lineage_imports_runtime:
        hard_failures.append(
            f"LINEAGE_IMPORTS_RUNTIME={lineage_imports_runtime[:10]}"
        )
    if reasoning_imports_runtime:
        hard_failures.append(
            f"REASONING_IMPORTS_RUNTIME={reasoning_imports_runtime[:10]}"
        )
    if reasoning_imports_mtl_graph:
        hard_failures.append(
            f"REASONING_IMPORTS_MTL_GRAPH={reasoning_imports_mtl_graph[:10]}"
        )
    if models_spec_imports_higher:
        hard_failures.append(
            f"MODELS_SPEC_IMPORTS_HIGHER={models_spec_imports_higher[:10]}"
        )
    if non_server_imports_server:
        hard_failures.append(f"NON_SERVER_IMPORTS_SERVER={non_server_imports_server[:10]}")
    if cross_pkg_rel_imports:
        hard_failures.append(f"CROSS_PKG_REL_IMPORTS={cross_pkg_rel_imports[:10]}")
    if yuanxu_requires_invalid:
        hard_failures.append(f"YUANXU_REQUIRES_INVALID={yuanxu_requires_invalid[:10]}")
    if build_spec_integrity_violations:
        hard_failures.append(
            f"BUILD_SPEC_INTEGRITY_VIOLATIONS={build_spec_integrity_violations[:10]}"
        )
    if build_spec_unlisted_modules:
        hard_failures.append(
            f"BUILD_SPEC_UNLISTED_MODULES={build_spec_unlisted_modules[:10]}"
        )
    if pkg_missing_build_ss:
        hard_failures.append(f"PKG_MISSING_BUILD_SS={pkg_missing_build_ss[:10]}")
    if bare_string_contains:
        hard_failures.append(f"BARE_STRING_CONTAINS={bare_string_contains[:10]}")
    if raw_ffi_imports_outside_adapter:
        hard_failures.append(
            f"RAW_FFI_IMPORTS_OUTSIDE_ADAPTER={raw_ffi_imports_outside_adapter[:10]}"
        )
    if raw_os_proc_spawns_outside_port:
        hard_failures.append(
            f"RAW_OS_PROCESS_SPAWNS_OUTSIDE_PORT={raw_os_proc_spawns_outside_port[:10]}"
        )
    if raw_clock_outside_port:
        hard_failures.append(
            f"RAW_PHYSICAL_CLOCK_OUTSIDE_PORT={raw_clock_outside_port[:10]}"
        )
    if raw_file_io_outside_port:
        hard_failures.append(
            f"RAW_FILE_IO_OUTSIDE_PORT={raw_file_io_outside_port[:10]}"
        )
    if raw_net_io_outside_port:
        hard_failures.append(
            f"RAW_NET_IO_OUTSIDE_PORT={raw_net_io_outside_port[:10]}"
        )
    if obsolete_sidecar_refs:
        hard_failures.append(
            f"OBSOLETE_SIDECAR_REFS={obsolete_sidecar_refs[:10]}"
        )
    if raw_os_pid_outside_port:
        hard_failures.append(
            f"RAW_OS_PID_OUTSIDE_PORT={raw_os_pid_outside_port[:10]}"
        )
    if raw_os_signal_outside_port:
        hard_failures.append(
            f"RAW_OS_SIGNAL_OUTSIDE_PORT={raw_os_signal_outside_port[:10]}"
        )
    if raw_vm_proc_count_outside_port:
        hard_failures.append(
            f"RAW_VM_PROC_COUNT_OUTSIDE_PORT={raw_vm_proc_count_outside_port[:10]}"
        )
    if raw_system_type_outside_port:
        hard_failures.append(
            f"RAW_SYSTEM_TYPE_OUTSIDE_PORT={raw_system_type_outside_port[:10]}"
        )
    if raw_current_dir_outside_port:
        hard_failures.append(
            f"RAW_CURRENT_DIR_OUTSIDE_PORT={raw_current_dir_outside_port[:10]}"
        )
    if raw_std_os_imports_outside_port:
        hard_failures.append(
            f"RAW_STD_OS_IMPORTS_OUTSIDE_PORT={raw_std_os_imports_outside_port[:10]}"
        )
    if raw_command_line_outside_port:
        hard_failures.append(
            f"RAW_COMMAND_LINE_OUTSIDE_PORT={raw_command_line_outside_port[:10]}"
        )
    if raw_process_exit_outside_port:
        hard_failures.append(
            f"RAW_PROCESS_EXIT_OUTSIDE_PORT={raw_process_exit_outside_port[:10]}"
        )
    if raw_cond_expand_os_outside_port:
        hard_failures.append(
            f"RAW_COND_EXPAND_OS_OUTSIDE_PORT={raw_cond_expand_os_outside_port[:10]}"
        )
    if raw_http_server_outside_port:
        hard_failures.append(
            f"RAW_STD_NET_HTTP_SERVER_OUTSIDE_PORT={raw_http_server_outside_port[:10]}"
        )
    if raw_http_client_outside_port:
        hard_failures.append(
            f"RAW_STD_NET_HTTP_CLIENT_OUTSIDE_PORT={raw_http_client_outside_port[:10]}"
        )
    if raw_os_entropy_outside_port:
        hard_failures.append(
            f"RAW_OS_ENTROPY_OUTSIDE_PORT={raw_os_entropy_outside_port[:10]}"
        )
    if raw_file_info_accessors_outside_port:
        hard_failures.append(
            f"RAW_FILE_INFO_ACCESSORS_OUTSIDE_PORT={raw_file_info_accessors_outside_port[:10]}"
        )
    if raw_misc_ports_outside_port:
        hard_failures.append(
            f"RAW_STD_MISC_PORTS_OUTSIDE_PORT={raw_misc_ports_outside_port[:10]}"
        )
    if raw_console_port_outside_port:
        hard_failures.append(
            f"RAW_PHYSICAL_CONSOLE_PORT_OUTSIDE_PORT={raw_console_port_outside_port[:10]}"
        )
    if raw_bare_stdio_outside_port:
        hard_failures.append(
            f"RAW_BARE_STDIO_OUTSIDE_PORT={raw_bare_stdio_outside_port[:10]}"
        )
    if raw_std_net_any_outside_port:
        hard_failures.append(
            f"RAW_STD_NET_ANY_OUTSIDE_PORT={raw_std_net_any_outside_port[:10]}"
        )
    if raw_std_crypto_any_outside_port:
        hard_failures.append(
            f"RAW_STD_CRYPTO_ANY_OUTSIDE_PORT={raw_std_crypto_any_outside_port[:10]}"
        )
    if raw_std_ensemble_any_outside_port:
        hard_failures.append(
            f"RAW_STD_ENSEMBLE_ANY_OUTSIDE_PORT={raw_std_ensemble_any_outside_port[:10]}"
        )
    if raw_std_io_phys_open_outside_port:
        hard_failures.append(
            f"RAW_STD_IO_PHYSICAL_OPEN_OUTSIDE_PORT={raw_std_io_phys_open_outside_port[:10]}"
        )
    if raw_path_expand_norm_outside_port:
        hard_failures.append(
            f"RAW_PATH_EXPAND_OR_NORMALIZE_OUTSIDE_PORT={raw_path_expand_norm_outside_port[:10]}"
        )
    if raw_hardcoded_os_bin_path_outside_port:
        hard_failures.append(
            f"RAW_HARDCODED_OS_BIN_PATH_OUTSIDE_PORT={raw_hardcoded_os_bin_path_outside_port[:10]}"
        )
    if raw_vm_intrinsic_outside_port:
        hard_failures.append(
            f"RAW_GAMBIT_VM_INTRINSIC_OUTSIDE_PORT={raw_vm_intrinsic_outside_port[:10]}"
        )
    if raw_env_mutation_outside_port:
        hard_failures.append(
            f"RAW_ENV_MUTATION_OUTSIDE_PORT={raw_env_mutation_outside_port[:10]}"
        )
    if raw_proc_handle_ops_outside_port:
        hard_failures.append(
            f"RAW_PROCESS_HANDLE_OPS_OUTSIDE_PORT={raw_proc_handle_ops_outside_port[:10]}"
        )
    if raw_file_time_mut_outside_port:
        hard_failures.append(
            f"RAW_FILE_TIME_MUTATION_OUTSIDE_PORT={raw_file_time_mut_outside_port[:10]}"
        )
    if raw_thread_prio_outside_port:
        hard_failures.append(
            f"RAW_THREAD_PRIORITY_OUTSIDE_PORT={raw_thread_prio_outside_port[:10]}"
        )
    if non_runtime_imports_substrate_bridge:
        hard_failures.append(
            f"NON_RUNTIME_IMPORTS_SUBSTRATE_BRIDGE={non_runtime_imports_substrate_bridge[:10]}"
        )
    if raw_hardcoded_os_prefix_path_outside_port:
        hard_failures.append(
            f"RAW_HARDCODED_OS_PREFIX_PATH_OUTSIDE_PORT={raw_hardcoded_os_prefix_path_outside_port[:10]}"
        )
    if non_substrate_imports_host_os_probe:
        hard_failures.append(
            f"NON_SUBSTRATE_IMPORTS_HOST_OS_PROBE={non_substrate_imports_host_os_probe[:10]}"
        )
    if non_substrate_imports_substrate_isa_bridge:
        hard_failures.append(
            f"NON_SUBSTRATE_IMPORTS_SUBSTRATE_ISA_BRIDGE={non_substrate_imports_substrate_isa_bridge[:10]}"
        )
    if non_substrate_imports_decoupled_substrate_modules:
        hard_failures.append(
            f"NON_SUBSTRATE_IMPORTS_DECOUPLED_SUBSTRATE_MODULES={non_substrate_imports_decoupled_substrate_modules[:10]}"
        )
    if non_substrate_imports_non_adapter_substrate_bridge:
        hard_failures.append(
            f"NON_SUBSTRATE_IMPORTS_NON_ADAPTER_SUBSTRATE_BRIDGE={non_substrate_imports_non_adapter_substrate_bridge[:10]}"
        )
    if substrate_bridge_allowlist_violations:
        hard_failures.append(
            f"SUBSTRATE_BRIDGE_ALLOWLIST_VIOLATION={substrate_bridge_allowlist_violations[:10]}"
        )
    if raw_processor_id_outside_port:
        hard_failures.append(
            f"RAW_PROCESSOR_ID_OUTSIDE_PORT={raw_processor_id_outside_port[:10]}"
        )
    if repo_excised_substrate_shim_refs:
        hard_failures.append(
            f"REPO_EXCISED_SUBSTRATE_SHIM_REFS={repo_excised_substrate_shim_refs[:10]}"
        )
    if raw_thread_lifecycle_outside_port:
        hard_failures.append(
            f"RAW_THREAD_LIFECYCLE_OUTSIDE_PORT={raw_thread_lifecycle_outside_port[:10]}"
        )
    if raw_socket_handle_io_outside_port:
        hard_failures.append(
            f"RAW_SOCKET_HANDLE_IO_OUTSIDE_PORT={raw_socket_handle_io_outside_port[:10]}"
        )
    if raw_vm_object_hash_outside_port:
        hard_failures.append(
            f"RAW_VM_OBJECT_HASH_OUTSIDE_PORT={raw_vm_object_hash_outside_port[:10]}"
        )
    if blind_gpu_adapter_caller_violations:
        hard_failures.append(
            f"BLIND_GPU_ADAPTER_CALLER_ALLOWLIST_VIOLATION={blind_gpu_adapter_caller_violations[:10]}"
        )
    if raw_std_io_import_outside_port:
        hard_failures.append(
            f"RAW_STD_IO_IMPORT_OUTSIDE_PORT={raw_std_io_import_outside_port[:10]}"
        )
    if raw_port_lifecycle_subu8_outside_port:
        hard_failures.append(
            f"RAW_PORT_LIFECYCLE_AND_SUBU8_OUTSIDE_PORT={raw_port_lifecycle_subu8_outside_port[:10]}"
        )
    if hardcoded_cache_build_path_outside_port:
        hard_failures.append(
            f"HARDCODED_CACHE_BUILD_PATH_OUTSIDE_PORT={hardcoded_cache_build_path_outside_port[:10]}"
        )
    if hardcoded_loopback_addr_outside_port:
        hard_failures.append(
            f"HARDCODED_LOOPBACK_ADDR_OUTSIDE_PORT={hardcoded_loopback_addr_outside_port[:10]}"
        )
    if hardcoded_toolchain_bin_outside_port:
        hard_failures.append(
            f"HARDCODED_TOOLCHAIN_BIN_OUTSIDE_PORT={hardcoded_toolchain_bin_outside_port[:10]}"
        )
    if dual_write_legacy_shadow_state:
        hard_failures.append(
            f"DUAL_WRITE_LEGACY_SHADOW_STATE={dual_write_legacy_shadow_state[:10]}"
        )
    if serving_boundary_legacy_shackles:
        hard_failures.append(
            f"SERVING_BOUNDARY_LEGACY_SHACKLES={serving_boundary_legacy_shackles[:10]}"
        )
    if wire_lease_clos_epoch_legacy_shackles:
        hard_failures.append(
            f"WIRE_LEASE_CLOS_EPOCH_LEGACY_SHACKLES={wire_lease_clos_epoch_legacy_shackles[:10]}"
        )
    if slab_lifecycle_gossip_abduction_legacy_shackles:
        hard_failures.append(
            f"SLAB_LIFECYCLE_GOSSIP_ABDUCTION_LEGACY_SHACKLES={slab_lifecycle_gossip_abduction_legacy_shackles[:10]}"
        )
    if atomic_lifecycle_cluster_timeline_legacy_shackles:
        hard_failures.append(
            f"ATOMIC_LIFECYCLE_CLUSTER_TIMELINE_LEGACY_SHACKLES={atomic_lifecycle_cluster_timeline_legacy_shackles[:10]}"
        )
    if single_authority_emmu_inline_counter_track_shackles:
        hard_failures.append(
            f"SINGLE_AUTHORITY_EMMU_INLINE_COUNTER_TRACK_SHACKLES={single_authority_emmu_inline_counter_track_shackles[:10]}"
        )
    if device_agnostic_decode_actuator_jacobi_telemetry_shackles:
        hard_failures.append(
            f"DEVICE_AGNOSTIC_DECODE_ACTUATOR_JACOBI_TELEMETRY_SHACKLES={device_agnostic_decode_actuator_jacobi_telemetry_shackles[:10]}"
        )
    if disjoint_cascade_slab_zero_alloc_proposal_truthful_containment_shackles:
        hard_failures.append(
            f"DISJOINT_CASCADE_SLAB_ZERO_ALLOC_PROPOSAL_TRUTHFUL_CONTAINMENT_SHACKLES={disjoint_cascade_slab_zero_alloc_proposal_truthful_containment_shackles[:10]}"
        )
    if eager_cap_materialization_and_reply_fault_isolation_violations:
        hard_failures.append(
            f"EAGER_CAPABILITY_MATERIALIZATION_AND_DIRECT_REPLY_FAULT_ISOLATION_VIOLATIONS={eager_cap_materialization_and_reply_fault_isolation_violations[:10]}"
        )
    if transitive_registry_mat_and_regime_load_fault_violations:
        hard_failures.append(
            f"TRANSITIVE_REGISTRY_MATERIALIZATION_AND_REGIME_LOAD_FAULT_VIOLATIONS={transitive_registry_mat_and_regime_load_fault_violations[:10]}"
        )
    if actor_ctrl_fault_acct_and_mat_violations:
        hard_failures.append(
            f"ACTOR_CONTROL_PLANE_FAULT_ACCOUNTING_AND_MATERIALIZATION_VIOLATIONS={actor_ctrl_fault_acct_and_mat_violations[:10]}"
        )
    if concurrency_lane_fault_and_atomic_rpc_violations:
        hard_failures.append(
            f"CONCURRENCY_LANE_FAULT_ACCOUNTING_AND_ATOMIC_RPC_VIOLATIONS={concurrency_lane_fault_and_atomic_rpc_violations[:10]}"
        )
    if concurrency_pool_actor_teardown_and_atomic_state_violations:
        hard_failures.append(
            f"CONCURRENCY_POOL_ACTOR_TEARDOWN_AND_ATOMIC_STATE_VIOLATIONS={concurrency_pool_actor_teardown_and_atomic_state_violations[:10]}"
        )
    if http_and_scheduler_plane_violations:
        hard_failures.append(
            f"HTTP_AND_SCHEDULER_PLANE_FAULT_ACCOUNTING_AND_ATOMIC_STATE_VIOLATIONS={http_and_scheduler_plane_violations[:10]}"
        )
    if residency_transport_mesh_cadence_violations:
        hard_failures.append(
            f"RESIDENCY_TRANSPORT_MESH_AND_CADENCE_FAULT_SAFETY_VIOLATIONS={residency_transport_mesh_cadence_violations[:10]}"
        )
    if residency_storage_session_actor_violations:
        hard_failures.append(
            f"RESIDENCY_STORAGE_SESSION_AND_ACTOR_FAULT_SAFETY_VIOLATIONS={residency_storage_session_actor_violations[:10]}"
        )
    if global_prod_silent_void_and_atomic_handoff_violations:
        hard_failures.append(
            f"GLOBAL_PROD_SILENT_VOID_CATCHES_AND_ATOMIC_HANDOFF_VIOLATIONS={global_prod_silent_void_and_atomic_handoff_violations[:10]}"
        )
    if global_prod_silent_exc_and_cross_thread_box_violations:
        hard_failures.append(
            f"GLOBAL_PROD_SILENT_EXCEPTION_CATCHERS_AND_CROSS_THREAD_BOX_VIOLATIONS={global_prod_silent_exc_and_cross_thread_box_violations[:10]}"
        )
    if global_prod_runtime_silent_fallback_catch_violations:
        hard_failures.append(
            f"GLOBAL_PROD_RUNTIME_SILENT_FALLBACK_CATCH_VIOLATIONS={global_prod_runtime_silent_fallback_catch_violations[:10]}"
        )
    if global_prod_universal_exc_and_direct_cap_violations:
        hard_failures.append(
            f"GLOBAL_PROD_UNIVERSAL_EXCEPTION_ACCOUNTING_AND_ZERO_CAPABILITY_PROBE_VIOLATIONS={global_prod_universal_exc_and_direct_cap_violations[:10]}"
        )
    if global_prod_defstruct_atomic_and_fifo_violations:
        hard_failures.append(
            f"GLOBAL_PROD_DEFSTRUCT_ATOMIC_CELL_AND_SERVING_FIFO_VIOLATIONS={global_prod_defstruct_atomic_and_fifo_violations[:10]}"
        )
    if global_prod_poo_slot_atomic_cell_violations:
        hard_failures.append(
            f"GLOBAL_PROD_POO_SLOT_ATOMIC_CELL_VIOLATIONS={global_prod_poo_slot_atomic_cell_violations[:10]}"
        )
    if global_prod_raw_box_violations:
        hard_failures.append(
            f"GLOBAL_PROD_RAW_BOX_VIOLATIONS={global_prod_raw_box_violations[:10]}"
        )
    if global_prod_atomic_box_nonatomic_rmw_violations:
        hard_failures.append(
            f"GLOBAL_PROD_ATOMIC_BOX_NONATOMIC_RMW_VIOLATIONS={global_prod_atomic_box_nonatomic_rmw_violations[:10]}"
        )
    if global_prod_atomic_fxbox_direct_rmw_violations:
        hard_failures.append(
            f"GLOBAL_PROD_ATOMIC_FXBOX_DIRECT_RMW_VIOLATIONS={global_prod_atomic_fxbox_direct_rmw_violations[:10]}"
        )
    if global_prod_unlocked_lexical_atomic_box_rmw_violations:
        hard_failures.append(
            f"GLOBAL_PROD_UNLOCKED_LEXICAL_ATOMIC_BOX_RMW_VIOLATIONS={global_prod_unlocked_lexical_atomic_box_rmw_violations[:10]}"
        )
    if global_prod_unlocked_atomic_box_toctou_violations:
        hard_failures.append(
            f"GLOBAL_PROD_UNLOCKED_ATOMIC_BOX_TOCTOU_VIOLATIONS={global_prod_unlocked_atomic_box_toctou_violations[:10]}"
        )
    if global_prod_unlocked_atomic_fxbox_toctou_and_rmw_violations:
        hard_failures.append(
            f"GLOBAL_PROD_UNLOCKED_ATOMIC_FXBOX_TOCTOU_AND_RMW_VIOLATIONS={global_prod_unlocked_atomic_fxbox_toctou_and_rmw_violations[:10]}"
        )
    if global_prod_unlocked_same_fn_atomic_ref_set_violations:
        hard_failures.append(
            f"GLOBAL_PROD_UNLOCKED_SAME_FN_ATOMIC_REF_SET_VIOLATIONS={global_prod_unlocked_same_fn_atomic_ref_set_violations[:10]}"
        )
    if global_prod_relaxed_atomic_box_or_fxbox_write_violations:
        hard_failures.append(
            f"GLOBAL_PROD_RELAXED_ATOMIC_BOX_OR_FXBOX_WRITE_VIOLATIONS={global_prod_relaxed_atomic_box_or_fxbox_write_violations[:10]}"
        )
    if global_prod_seqlock_missing_memory_fence_violations:
        hard_failures.append(
            f"GLOBAL_PROD_SEQLOCK_MISSING_MEMORY_FENCE_VIOLATIONS={global_prod_seqlock_missing_memory_fence_violations[:10]}"
        )
    if global_prod_unlocked_shared_table_or_stats_rmw_violations:
        hard_failures.append(
            f"GLOBAL_PROD_UNLOCKED_SHARED_TABLE_OR_STATS_RMW_VIOLATIONS={global_prod_unlocked_shared_table_or_stats_rmw_violations[:10]}"
        )
    if global_prod_mixed_atomic_struct_and_raw_relaxed_violations:
        hard_failures.append(
            f"GLOBAL_PROD_MIXED_ATOMIC_STRUCT_AND_RAW_RELAXED_VIOLATIONS={global_prod_mixed_atomic_struct_and_raw_relaxed_violations[:10]}"
        )
    if entropy_decode_legacy_shackles:
        hard_failures.append(
            f"ENTROPY_DECODE_LEGACY_SHACKLES={entropy_decode_legacy_shackles[:10]}"
        )
    if live_native_prod_filenames:
        hard_failures.append(
            f"PROD_LIVE_NATIVE_FILENAMES={live_native_prod_filenames[:10]}"
        )
    if redundant_live_native_defs:
        hard_failures.append(
            f"PROD_REDUNDANT_LIVE_NATIVE_DEFS={redundant_live_native_defs[:10]}"
        )
    if legacy_hits or smp_hits or milestone_code_hits or milestone_comment_hits or stale_mutex_comment_hits or digit_filenames:
        hard_failures.append(
            f"HYGIENE={legacy_hits}/{smp_hits}/{milestone_code_hits}/{milestone_comment_hits}/{stale_mutex_comment_hits}/{len(digit_filenames)}"
        )
    if feat_stray_ss_files:
        hard_failures.append(f"FEATURE_STRAY_SS={feat_stray_ss_files[:10]}")
    if feat_missing_triad:
        hard_failures.append(f"FEATURE_MISSING_TRIAD={feat_missing_triad[:10]}")
    if feat_bad_interface_schema:
        hard_failures.append(f"FEATURE_BAD_INTERFACE_SCHEMA={feat_bad_interface_schema[:10]}")
    if feat_weak_types_contract:
        hard_failures.append(f"FEATURE_WEAK_TYPES_CONTRACT={feat_weak_types_contract[:10]}")
    if core_pkg_missing_triad:
        hard_failures.append(f"CORE_PKG_MISSING_TRIAD={core_pkg_missing_triad[:10]}")
    if std_workload_namespace_violations:
        hard_failures.append(f"STD_WORKLOAD_NAMESPACE={std_workload_namespace_violations[:10]}")
    if poo_record_any_violations:
        hard_failures.append(f"POO_RECORD_ANY={poo_record_any_violations[:10]}")
    if poo_unsealed_contract_violations:
        hard_failures.append(f"POO_UNSEALED_CONTRACTS={poo_unsealed_contract_violations[:10]}")

    if hard_failures:
        print("CHECKLIST_HARD_GATE=FAIL:", ", ".join(hard_failures))
        return 1
    print("CHECKLIST_HARD_GATE=PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
