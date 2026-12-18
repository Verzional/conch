import Darwin

/// Raises the process's open-file-descriptor soft limit. GUI apps launched by `launchd` default
/// to a soft limit of 256, which is easily exhausted by multiple Ghostty PTY surfaces, SQLite,
/// FSEvents streams, and concurrent `git` subprocess pipes (causing `EMFILE` spawn failures).
nonisolated enum ProcessLimits {
    @discardableResult
    static func raiseFileDescriptorLimit(target: rlim_t = 10_240) -> rlim_t {
        var limit = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &limit) == 0 else { return 0 }

        // `RLIM_INFINITY` is not imported into Swift; on Darwin it equals `(1 << 63) - 1`.
        let infinity = rlim_t(Int64.max)
        let ceiling: rlim_t =
            (limit.rlim_max >= infinity) ? target : min(target, limit.rlim_max)
        guard limit.rlim_cur < ceiling else { return limit.rlim_cur }

        var updated = limit
        updated.rlim_cur = ceiling
        if setrlimit(RLIMIT_NOFILE, &updated) == 0 {
            return ceiling
        }

        let fallback = min(4096, ceiling)
        if fallback > limit.rlim_cur {
            updated.rlim_cur = fallback
            if setrlimit(RLIMIT_NOFILE, &updated) == 0 {
                return fallback
            }
        }

        var current = rlimit()
        return getrlimit(RLIMIT_NOFILE, &current) == 0 ? current.rlim_cur : limit.rlim_cur
    }

    static func currentFileDescriptorLimits() -> (soft: UInt64, hard: UInt64) {
        var limit = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &limit) == 0 else { return (0, 0) }
        return (UInt64(limit.rlim_cur), UInt64(limit.rlim_max))
    }
}
