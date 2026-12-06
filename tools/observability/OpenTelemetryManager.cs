using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.Diagnostics.Metrics;
using System.Threading;
using System.Threading.Channels;
using System.Threading.Tasks;
using Godot;
using Microsoft.Extensions.Logging;
using OpenTelemetry;
using OpenTelemetry.Logs;
using OpenTelemetry.Metrics;
using OpenTelemetry.Resources;
using OpenTelemetry.Trace;

/// <summary>
/// The OpenTelemetry bridge (logs, metrics, traces over OTLP/gRPC).
///
/// Three rules, in this order:
///   1. OFF costs nothing. Nothing is built, no socket is open, every GDS_* call returns at once. It is
///      switched on and off WHILE THE GAME RUNS (GDS_Enable / GDS_Disable, see obs.gd); `enabled=true` in
///      client.ini only decides the state at boot.
///   2. ON never blocks the game. The caller's thread only does a bounded, lock-free TryWrite into a queue
///      (logs) or hands the SDK a measurement (metrics, traces); a worker thread does the formatting and
///      the SDK's own batch threads do the network. A full queue DROPS the line and counts it
///      (GDS_DroppedLogs): losing a log line is acceptable, a hitch is not.
///   3. Traces are sampled (`traceSampleRatio`, default 0.1), so an unsampled span costs one failed
///      StartActivity (null) and nothing else.
///
/// The providers used to be `using var` locals of the start-up block: they were disposed as soon as that
/// block ended, so metrics and traces were never exported -- only logs, whose factory was kept in a field.
/// They are fields now, disposed by GDS_Disable / _ExitTree.
/// </summary>
public partial class OpenTelemetryManager : Node
{
    public static OpenTelemetryManager Instance { get; private set; }

    private const string SERVICE_NAME = "DyingStar";
    private const string SERVICE_TYPE = "GameEngine";
    private const string SECTION_CONF = "observability";

    /// <summary>Bound of the log queue: a few seconds of a very chatty client.</summary>
    private const int LOG_QUEUE_CAPACITY = 2048;
    /// <summary>Open spans kept by id: a span never stopped would otherwise live for ever.</summary>
    private const int MAX_ACTIVE_ACTIVITIES = 256;
    private const int EXPORT_TIMEOUT_MS = 5000;
    private const int LOG_EXPORT_DELAY_MS = 5000;
    private const int METRIC_EXPORT_INTERVAL_MS = 15000;

    private static readonly ConfigFile _configFile = new ConfigFile();
    private static bool isServer = false;

    // --- Settings read from the ini (the state is applied by GDS_Enable) -----------------------------------
    private static bool _configuredOn = false;
    private static string _collectorHost = "";
    private static string _environment = "";
    private static double _traceSampleRatio = 0.1;
    private static LogLevelType CurrentLevel = LogLevelType.Information;

    // --- Live state ----------------------------------------------------------------------------------------
    private static volatile bool _enabled = false;
    private static readonly object _gate = new();
    private static ILoggerFactory _loggerFactory;
    private static ILogger _logger;
    private static TracerProvider _tracerProvider;
    private static MeterProvider _meterProvider;
    private static Channel<LogItem> _logQueue;
    private static long _dropped = 0;
    /// <summary>
    /// The account id (Keycloak `sub`) of the player, attached to LOGS and SPANS so that support can search one player.
    /// Never a metric label or a resource attribute: one value per player would be one series per player.
    /// </summary>
    private static volatile string _playerId = "";

    // Sources for tracing and metrics. Static on purpose: they outlive an enable/disable cycle, the
    // providers (created per cycle) are what subscribe to them.
    private static readonly ActivitySource ActivitySource = new(SERVICE_NAME);
    private static readonly Meter Meter = new(SERVICE_NAME, SERVICE_TYPE);

    private static readonly ConcurrentDictionary<string, object> DynamicMetrics = new();
    private static readonly ConcurrentDictionary<string, Activity> ActiveActivities = new();

    private readonly record struct LogItem(
        LogLevelType Level, string Section, string Message, KeyValuePair<string, object>[] Tags);

    public override void _Ready()
    {
        Instance = this;
        if (Godot.OS.HasFeature("dedicated_server"))
        {
            isServer = true;
        }
        LoadConfig();
    }

    /// <summary>Reads the [observability] section. Starts nothing: obs.gd decides, then calls GDS_Enable.</summary>
    private static void LoadConfig()
    {
        try
        {
            // A dedicated server is configured by its environment only (DS_OBS_COLLECTOR, set by the chart): server.ini ships
            // `enabled=true` with a localhost collector, which would make every server pod try to export to nothing.
            var envCollector = System.Environment.GetEnvironmentVariable("DS_OBS_COLLECTOR");
            if (isServer)
            {
                _collectorHost = envCollector ?? "";
                _configuredOn = !string.IsNullOrEmpty(_collectorHost);
                return;
            }
            bool loaded = false;
            foreach (var path in ConfigCandidates())
            {
                if (_configFile.Load(path) == Error.Ok) { loaded = true; break; }
            }
            if (!loaded) return;

            if (!Enum.TryParse<LogLevelType>(_configFile.GetValue(SECTION_CONF, "level", "Information").AsString(), true, out var confLevel))
                confLevel = LogLevelType.Information;
            CurrentLevel = confLevel;
            _environment = _configFile.GetValue(SECTION_CONF, "environnement", "").AsString();
            _collectorHost = _configFile.GetValue(SECTION_CONF, "collectorHost", "").AsString();
            _traceSampleRatio = Math.Clamp(_configFile.GetValue(SECTION_CONF, "traceSampleRatio", 0.1).AsDouble(), 0.0, 1.0);
            _configuredOn = _configFile.GetValue(SECTION_CONF, "enabled", false).AsBool();
        }
        catch (Exception ex)
        {
            GD.PrintErr($"[Obs] cannot read the [observability] config: {ex.Message}");
        }
    }

    /// <summary>The same places ClientConfig looks in, so one client.ini serves both.</summary>
    private static List<string> ConfigCandidates()
    {
        if (isServer) return new List<string> { "res://server.ini" };
        var list = new List<string> { "client.ini" };
        var exeDir = Godot.OS.GetExecutablePath().GetBaseDir();
        if (!string.IsNullOrEmpty(exeDir)) list.Add(exeDir.PathJoin("client.ini"));
        list.Add("user://client.ini");
        list.Add("res://client.ini");
        return list;
    }

    // ------------------------------------------------------------------------------------------------------
    // Start / stop, while the game runs
    // ------------------------------------------------------------------------------------------------------

    /// <summary>Sets the account id carried by logs and spans from now on ("" removes it).</summary>
    public static void GDS_SetPlayer(string id) => _playerId = id ?? "";

    /// <summary>`enabled=true` in the ini: the state to take at boot.</summary>
    public static bool GDS_IsConfiguredOn() => _configuredOn && _collectorHost != "";

    /// <summary>True while the export is running.</summary>
    public static bool GDS_IsEnabled() => _enabled;

    /// <summary>Log lines lost because the queue was full, since the process started.</summary>
    public static long GDS_DroppedLogs() => Interlocked.Read(ref _dropped);

    /// <summary>
    /// Starts the export. [param resourceAttrs] describes the machine and the build (see obs.gd): they are
    /// attached to every log, metric and span. Safe to call twice (the second call does nothing).
    /// </summary>
    public static bool GDS_Enable(Godot.Collections.Dictionary resourceAttrs = null, bool withLogs = true)
    {
        lock (_gate)
        {
            if (_enabled) return true;
            if (string.IsNullOrEmpty(_collectorHost))
            {
                GD.PrintErr("[Obs] cannot enable: no collectorHost in the [observability] section of client.ini");
                return false;
            }
            try
            {
                var uri = new Uri(_collectorHost);
                var resourceBuilder = ResourceBuilder.CreateDefault()
                    .AddService(SERVICE_NAME, SERVICE_TYPE, autoGenerateServiceInstanceId: false,
                        serviceInstanceId: isServer ? System.Environment.GetEnvironmentVariable("HOSTNAME") : null)
                    // No service.instance.id: the SDK would generate a UUID per launch, which Prometheus turns into the
                    // `instance` label and Loki into a stream label: one new series per session, and no more summing of
                    // the players of one machine class.
                    .AddAttributes(new[]
                    {
                        new KeyValuePair<string, object>("origin", isServer ? "server" : "client"),
                        new KeyValuePair<string, object>("environment", _environment),
                    });
                if (resourceAttrs != null)
                    resourceBuilder.AddAttributes(ConvertTags(resourceAttrs));

                if (withLogs)
                {
                    // Logs. No JSON console sink any more: it echoed every forwarded line to stdout a second time.
                    _loggerFactory = LoggerFactory.Create(builder =>
                    {
                        builder.AddOpenTelemetry(options =>
                        {
                            options.SetResourceBuilder(resourceBuilder);
                            options.IncludeScopes = true;
                            options.IncludeFormattedMessage = true;
                            options.AddOtlpExporter(otlp =>
                            {
                                otlp.Endpoint = uri;
                                otlp.TimeoutMilliseconds = EXPORT_TIMEOUT_MS;
                                otlp.BatchExportProcessorOptions = new()
                                {
                                    MaxQueueSize = LOG_QUEUE_CAPACITY,
                                    MaxExportBatchSize = 512,
                                    ScheduledDelayMilliseconds = LOG_EXPORT_DELAY_MS,
                                    ExporterTimeoutMilliseconds = EXPORT_TIMEOUT_MS,
                                };
                            });
                        });
                        builder.SetMinimumLevel(LogLevel.Trace);
                    });
                    _logger = _loggerFactory.CreateLogger<OpenTelemetryManager>();
                }

                // Traces, sampled.
                _tracerProvider = Sdk.CreateTracerProviderBuilder()
                    .SetResourceBuilder(resourceBuilder)
                    .AddSource(SERVICE_NAME)
                    .SetSampler(new ParentBasedSampler(new TraceIdRatioBasedSampler(_traceSampleRatio)))
                    .AddOtlpExporter(options =>
                    {
                        options.Endpoint = uri;
                        options.TimeoutMilliseconds = EXPORT_TIMEOUT_MS;
                        options.BatchExportProcessorOptions = new()
                        {
                            MaxQueueSize = 1024,
                            MaxExportBatchSize = 256,
                            ScheduledDelayMilliseconds = 5000,
                            ExporterTimeoutMilliseconds = EXPORT_TIMEOUT_MS,
                        };
                    })
                    .Build();

                // Metrics, one export every METRIC_EXPORT_INTERVAL_MS, in DELTA temporality. Every player of one machine
                // class carries the same labels (no session or machine identity, on purpose: see obs.gd), so cumulative
                // series would overwrite each other. Deltas ADD UP: Prometheus (otlp-deltatocumulative) sums them
                // into one series per combination of labels.
                _meterProvider = Sdk.CreateMeterProviderBuilder()
                    .SetResourceBuilder(resourceBuilder)
                    .AddMeter(SERVICE_NAME)
                    // Default buckets (0..10000, tuned for request latencies) put every frame time between 10 and 25.
                    .AddView("dyingstar.client.frame_*", Buckets(0.5, 1, 2, 4, 6, 8, 10, 12, 14, 16.7, 20, 25, 33, 50, 100, 250, 1000))
                    .AddView("dyingstar.client.fps", Buckets(5, 10, 15, 20, 30, 45, 60, 75, 90, 120, 144, 165, 240))
                    .AddView("dyingstar.client.memory_static", Buckets(256, 512, 1024, 2048, 3072, 4096, 6144, 8192, 12288, 16384))
                    .AddView("dyingstar.client.vram", Buckets(256, 512, 1024, 2048, 3072, 4096, 6144, 8192, 12288, 16384))
                    .AddView("dyingstar.client.draw_calls", Buckets(100, 250, 500, 1000, 2000, 4000, 8000, 16000))
                    .AddView("dyingstar.client.primitives", Buckets(1e5, 5e5, 1e6, 2e6, 5e6, 1e7, 2e7, 5e7))
                    .AddView("dyingstar.client.nodes", Buckets(1e3, 5e3, 1e4, 2e4, 5e4, 1e5, 2e5, 5e5))
                    .AddView("dyingstar.client.orphan_nodes", Buckets(0, 1, 10, 100, 1000, 10000))
                    .AddView("dyingstar.client.rtt_ms", Buckets(5, 10, 20, 30, 50, 80, 100, 150, 200, 300, 500, 1000))
                    .AddView("dyingstar.client.net_in_kbps", Buckets(1, 5, 10, 25, 50, 100, 250, 500, 1000, 2500, 5000, 10000))
                    .AddView("dyingstar.client.net_out_kbps", Buckets(1, 5, 10, 25, 50, 100, 250, 500, 1000, 2500, 5000, 10000))
                    .AddView("dyingstar.client.service_seconds", Buckets(0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10, 20))
                    .AddView("dyingstar.client.loading_seconds", Buckets(0.5, 1, 2, 5, 10, 20, 30, 60, 120, 300))
                    .AddView("dyingstar.client.auth_seconds", Buckets(0.05, 0.1, 0.25, 0.5, 1, 2, 5, 10, 30))
                    .AddView("dyingstar.client.connect_seconds", Buckets(0.1, 0.25, 0.5, 1, 2, 5, 10, 30))
                    .AddView("dyingstar.server.frame_*", Buckets(0.5, 1, 2, 4, 8, 12, 16.7, 20, 25, 33, 50, 100, 250, 1000))
                    .AddView("dyingstar.server.player_spawn_seconds", Buckets(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2, 5))
                    .AddView("dyingstar.server.phys_max_ms", Buckets(0.5, 1, 2, 4, 8, 12, 16.7, 25, 50, 100, 250))
                    .AddView("dyingstar.client.physics_active", Buckets(10, 50, 100, 250, 500, 1000, 5000))
                    .AddOtlpExporter((options, readerOptions) =>
                    {
                        options.Endpoint = uri;
                        options.TimeoutMilliseconds = EXPORT_TIMEOUT_MS;
                        readerOptions.TemporalityPreference = MetricReaderTemporalityPreference.Delta;
                        readerOptions.PeriodicExportingMetricReaderOptions.ExportIntervalMilliseconds = METRIC_EXPORT_INTERVAL_MS;
                    })
                    .Build();

                if (withLogs)
                {
                    // The worker that turns queued lines into ILogger calls, off the game's threads.
                    var queue = Channel.CreateBounded<LogItem>(new BoundedChannelOptions(LOG_QUEUE_CAPACITY)
                    {
                        FullMode = BoundedChannelFullMode.DropWrite,
                        SingleReader = true,
                        SingleWriter = false,
                    });
                    _logQueue = queue;
                    var logger = _logger;
                    _ = Task.Run(async () =>
                    {
                        try
                        {
                            await foreach (var item in queue.Reader.ReadAllAsync())
                                Emit(logger, item);
                        }
                        catch (Exception) { /* the queue was torn down */ }
                    });
                }

                _enabled = true;
                return true;
            }
            catch (Exception ex)
            {
                GD.PrintErr($"[Obs] cannot start the export: {ex.Message}");
                TearDown();
                return false;
            }
        }
    }

    /// <summary>Stops the export. The flush (up to the exporter timeout) runs on a worker thread, never on the caller's.</summary>
    public static void GDS_Disable()
    {
        lock (_gate)
        {
            if (!_enabled && _tracerProvider == null && _meterProvider == null && _loggerFactory == null) return;
            _enabled = false;
            TearDown();
        }
    }

    /// <summary>Called with _gate held: detaches everything, and disposes it in the background.</summary>
    private static void TearDown()
    {
        _enabled = false;
        var queue = _logQueue; _logQueue = null;
        var factory = _loggerFactory; _loggerFactory = null; _logger = null;
        var tracer = _tracerProvider; _tracerProvider = null;
        var meter = _meterProvider; _meterProvider = null;
        foreach (var activity in ActiveActivities.Values) activity.Dispose();
        ActiveActivities.Clear();
        queue?.Writer.TryComplete();
        _ = Task.Run(() =>
        {
            try { factory?.Dispose(); } catch (Exception) { }
            try { tracer?.Dispose(); } catch (Exception) { }
            try { meter?.Dispose(); } catch (Exception) { }
        });
    }

    // ------------------------------------------------------------------------------------------------------
    // Metrics
    // ------------------------------------------------------------------------------------------------------

    private static ExplicitBucketHistogramConfiguration Buckets(params double[] bounds)
        => new ExplicitBucketHistogramConfiguration { Boundaries = bounds };

    public static MetricType ParseMetricType(string type)
    {
        return type.ToLowerInvariant() switch
        {
            "counter" => MetricType.Counter,
            "updowncounter" => MetricType.UpDownCounter,
            "histogram" => MetricType.Histogram,
            "gauge" => MetricType.ObservableGauge,
            "observablecounter" => MetricType.ObservableCounter,
            "observableupdowncounter" => MetricType.ObservableUpDownCounter,
            _ => throw new ArgumentException($"Invalid metric type: {type}")
        };
    }

    public static void CreateMetric(string name, string type, string unit = null, string description = null,
    Func<Measurement<long>> longCallback = null, Func<Measurement<double>> doubleCallback = null)
    {
        if (DynamicMetrics.ContainsKey(name))
            return;

        var metricType = ParseMetricType(type);

        object metric = metricType switch
        {
            MetricType.Counter => Meter.CreateCounter<long>(name, unit ?? "", description ?? ""),
            MetricType.UpDownCounter => Meter.CreateUpDownCounter<long>(name, unit ?? "", description ?? ""),
            MetricType.Histogram => Meter.CreateHistogram<double>(name, unit ?? "", description ?? ""),
            MetricType.ObservableGauge => Meter.CreateObservableGauge(name, doubleCallback ?? (() => new Measurement<double>(0))),
            MetricType.ObservableCounter => Meter.CreateObservableCounter(name, longCallback ?? (() => new Measurement<long>(0))),
            MetricType.ObservableUpDownCounter => Meter.CreateObservableUpDownCounter(name, longCallback ?? (() => new Measurement<long>(0))),
            _ => throw new ArgumentOutOfRangeException(nameof(type), type, null)
        };

        DynamicMetrics.TryAdd(name, metric);
    }

    public static void AddToMetric(string name, long value, params KeyValuePair<string, object>[] tags)
    {
        if (!DynamicMetrics.TryGetValue(name, out var metric))
            return;
        if (metric is Counter<long> counter)
            counter.Add(value, tags);
        else if (metric is UpDownCounter<long> upDownCounter)
            upDownCounter.Add(value, tags);
    }

    public static void RecordToHistogram(string name, double value, params KeyValuePair<string, object>[] tags)
    {
        if (DynamicMetrics.TryGetValue(name, out var metric) && metric is Histogram<double> histogram)
            histogram.Record(value, tags);
    }

    public static void GDS_CreateMetric(string name, string type)
    {
        CreateMetric(name, type);
    }

    public static void GDS_AddToMetric(string name, long value, Godot.Collections.Dictionary tags = null)
    {
        if (!_enabled) return;
        AddToMetric(name, value, tags != null ? ConvertTags(tags) : Array.Empty<KeyValuePair<string, object>>());
    }

    public static void GDS_RecordHistogram(string name, double value, Godot.Collections.Dictionary tags = null)
    {
        if (!_enabled) return;
        RecordToHistogram(name, value, tags != null ? ConvertTags(tags) : Array.Empty<KeyValuePair<string, object>>());
    }

    private static readonly ConcurrentDictionary<string, double> GaugeValues = new();

    /// <summary>
    /// Sets a gauge (a value that goes up and down: nodes, memory, TPS). The caller, on the main thread, only stores a
    /// number; the SDK reads it from its own export thread, so no engine API is called off the main thread.
    /// </summary>
    public static void GDS_SetGauge(string name, double value)
    {
        if (!_enabled) return;
        if (GaugeValues.TryAdd(name, value))
        {
            var key = name;
            DynamicMetrics.TryAdd(name, Meter.CreateObservableGauge(name, () => new Measurement<double>(GaugeValues.TryGetValue(key, out var current) ? current : 0.0)));
        }
        else
        {
            GaugeValues[name] = value;
        }
    }

    private static KeyValuePair<string, object>[] ConvertTags(Godot.Collections.Dictionary tags)
    {
        var list = new List<KeyValuePair<string, object>>(tags.Count);
        foreach (var key in tags.Keys)
        {
            list.Add(new KeyValuePair<string, object>(key.ToString(), tags[key].Obj));
        }
        return list.ToArray();
    }

    // ------------------------------------------------------------------------------------------------------
    // Traces
    // ------------------------------------------------------------------------------------------------------

    /// <summary>Starts a span. Returns "" when the export is off, the span is not sampled, or too many are open.</summary>
    public static string GDS_StartActivity(string name, Godot.Collections.Dictionary tags = null)
    {
        if (!_enabled || ActiveActivities.Count >= MAX_ACTIVE_ACTIVITIES) return string.Empty;
        var activity = ActivitySource.StartActivity(name, ActivityKind.Internal);
        if (activity == null) return string.Empty;

        if (tags != null)
        {
            foreach (var key in tags.Keys)
            {
                activity.SetTag(key.ToString(), tags[key].Obj);
            }
        }
        var player = _playerId;
        if (player != "") activity.SetTag("player.id", player);

        var id = Guid.NewGuid().ToString();
        ActiveActivities[id] = activity;
        return id;
    }

    /// <summary>
    /// The W3C `traceparent` of an open span ("00-traceid-spanid-01"), to send as an HTTP header: Traefik and Keycloak then record their own
    /// spans as children of this one. "" for an unknown or already closed span, which is also what an unsampled span gives.
    /// </summary>
    public static string GDS_GetTraceparent(string id)
        => id != "" && ActiveActivities.TryGetValue(id, out var activity) ? (activity.Id ?? "") : "";

    public static void GDS_StopActivity(string id)
    {
        if (id != "" && ActiveActivities.TryRemove(id, out var activity))
            activity.Stop();
    }

    public static void GDS_AddTagsToActivity(string id, Godot.Collections.Dictionary tags)
    {
        if (id != "" && ActiveActivities.TryGetValue(id, out var activity))
        {
            foreach (var key in tags.Keys)
            {
                activity.SetTag(key.ToString(), tags[key].Obj);
            }
        }
    }

    // ------------------------------------------------------------------------------------------------------
    // Logs
    // ------------------------------------------------------------------------------------------------------

    /// <summary>The caller's whole cost: a level test and a TryWrite. Never blocks, drops when full.</summary>
    public static void LogWithLevel(LogLevelType level, string section, string message, Godot.Collections.Dictionary tags = null, Exception ex = null)
    {
        if (!_enabled || level < CurrentLevel)
            return;
        var queue = _logQueue;
        if (queue == null)
            return;
        var kvTags = tags != null && tags.Count > 0 ? ConvertTags(tags) : Array.Empty<KeyValuePair<string, object>>();
        if (!queue.Writer.TryWrite(new LogItem(level, section, message, kvTags)))
            Interlocked.Increment(ref _dropped);
    }

    /// <summary>Runs on the worker thread only.</summary>
    private static void Emit(ILogger logger, LogItem item)
    {
        var scope = new List<KeyValuePair<string, object>>(item.Tags) { new("section", item.Section) };
        var player = _playerId;
        if (player != "") scope.Add(new("player.id", player));
        using (logger.BeginScope(scope))
        {
            switch (item.Level)
            {
                case LogLevelType.Trace: logger.LogTrace(item.Message); break;
                case LogLevelType.Debug: logger.LogDebug(item.Message); break;
                case LogLevelType.Information: logger.LogInformation(item.Message); break;
                case LogLevelType.Warning: logger.LogWarning(item.Message); break;
                case LogLevelType.Error: logger.LogError(item.Message); break;
                case LogLevelType.Critical: logger.LogCritical(item.Message); break;
            }
        }
    }

    /// <summary>
    /// A log that is an EVENT (the machine description, a periodic summary), not a line of output: it is
    /// sent whatever `level` says, as long as the export is on. Same queue, same drop-on-full rule.
    /// </summary>
    public static void GDS_LogEvent(string section, string message, Godot.Collections.Dictionary tags = null)
    {
        if (!_enabled) return;
        var queue = _logQueue;
        if (queue == null) return;
        var kvTags = tags != null && tags.Count > 0 ? ConvertTags(tags) : Array.Empty<KeyValuePair<string, object>>();
        if (!queue.Writer.TryWrite(new LogItem(LogLevelType.Information, section, message, kvTags)))
            Interlocked.Increment(ref _dropped);
    }

    public static int GDS_GetLogLevelType()
    {
        return (int)CurrentLevel;
    }

    public static void GDS_Log(string level, string section, string message, Godot.Collections.Dictionary tags = null)
    {
        if (!Enum.TryParse<LogLevelType>(level, true, out var parsedLevel))
            parsedLevel = LogLevelType.Information;

        LogWithLevel(parsedLevel, section, message, tags);
    }

    public static void GDS_LogTrace(string section, string message, Godot.Collections.Dictionary tags = null) => LogWithLevel(LogLevelType.Trace, section, message, tags);

    public static void GDS_LogDebug(string section, string message, Godot.Collections.Dictionary tags = null) => LogWithLevel(LogLevelType.Debug, section, message, tags);

    public static void GDS_LogInformation(string section, string message, Godot.Collections.Dictionary tags = null) => LogWithLevel(LogLevelType.Information, section, message, tags);

    public static void GDS_LogWarning(string section, string message, Godot.Collections.Dictionary tags = null) => LogWithLevel(LogLevelType.Warning, section, message, tags);

    public static void GDS_LogError(string section, string message, Godot.Collections.Dictionary tags = null) => LogWithLevel(LogLevelType.Error, section, message, tags);

    public static void GDS_LogCritical(string section, string message, Godot.Collections.Dictionary tags = null) => LogWithLevel(LogLevelType.Critical, section, message, tags);

    public override void _ExitTree()
    {
        GDS_Disable();
        ActivitySource.Dispose();
        Meter.Dispose();
    }

}
