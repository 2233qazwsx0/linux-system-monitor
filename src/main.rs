use actix_files::{Files, NamedFile};
use actix_web::{web, App, Error, HttpRequest, HttpResponse, HttpServer, Result};
use chrono::Utc;
use futures_util::{SinkExt, StreamExt};
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use std::collections::VecDeque;
use std::path::PathBuf;
use std::sync::Arc;
use std::time::{Duration, Instant};
use sysinfo::{Disks, System};
use tokio::time::interval;
use tokio_tungstenite::{accept_async, tungstenite::Message};

const MAX_HISTORY_SIZE: usize = 3600;

#[derive(Clone, Serialize, Deserialize)]
pub struct CpuMetrics {
    pub usage: f32,
    pub per_core: Vec<f32>,
}

#[derive(Clone, Serialize, Deserialize)]
pub struct MemoryMetrics {
    pub total: u64,
    pub used: u64,
    pub usage_percent: f32,
}

#[derive(Clone, Serialize, Deserialize)]
pub struct DiskIoMetrics {
    pub read_bytes: u64,
    pub write_bytes: u64,
    pub read_speed: f64,
    pub write_speed: f64,
}

#[derive(Clone, Serialize, Deserialize)]
pub struct MetricsData {
    #[serde(rename = "type")]
    pub msg_type: String,
    pub timestamp: i64,
    pub cpu: CpuMetrics,
    pub memory: MemoryMetrics,
    pub disk_io: DiskIoMetrics,
}

#[derive(Clone, Serialize, Deserialize)]
pub struct HistoryEntry {
    pub timestamp: i64,
    pub value: f64,
}

#[derive(Clone, Serialize, Deserialize)]
pub struct HistoryResponse {
    pub metric: String,
    pub duration: i64,
    pub data: Vec<HistoryEntry>,
}

#[derive(Clone, Serialize, Deserialize)]
pub struct StatusResponse {
    pub uptime: i64,
    pub data_points: usize,
    pub server_time: i64,
}

struct MetricsEntry {
    timestamp: i64,
    cpu_usage: f32,
    cpu_per_core: Vec<f32>,
    memory_total: u64,
    memory_used: u64,
    disk_read_bytes: u64,
    disk_write_bytes: u64,
}

struct AppState {
    history: Arc<Mutex<VecDeque<MetricsEntry>>>,
    last_disk_read: Arc<Mutex<u64>>,
    last_disk_write: Arc<Mutex<u64>>,
    last_update_time: Arc<Mutex<Instant>>,
    start_time: Instant,
}

fn collect_metrics(state: &web::Data<AppState>) -> MetricsData {
    let mut sys = System::new_all();
    sys.refresh_all();

    let cpu_usage = sys.global_cpu_usage();
    let cpu_per_core: Vec<f32> = sys.cpus().iter().map(|c| c.cpu_usage()).collect();

    let memory_total = sys.total_memory();
    let memory_used = sys.used_memory();
    let memory_usage = if memory_total > 0 {
        (memory_used as f32 / memory_total as f32) * 100.0
    } else {
        0.0
    };

    let disks = Disks::new_with_refreshed_list();
    let mut total_read: u64 = 0;
    let mut total_write: u64 = 0;

    for disk in disks.list() {
        if let Some(stats) = disk.stats() {
            total_read += stats.read_bytes;
            total_write += stats.written_bytes;
        }
    }

    let now = Utc::now().timestamp();
    let last_time = {
        let lt = state.last_update_time.lock();
        *lt
    };

    let elapsed = last_time.elapsed().as_secs_f64();
    let last_read = *state.last_disk_read.lock();
    let last_write = *state.last_disk_write.lock();

    let read_speed = if elapsed > 0.0 && last_read > 0 {
        (total_read.saturating_sub(last_read)) as f64 / elapsed
    } else {
        0.0
    };

    let write_speed = if elapsed > 0.0 && last_write > 0 {
        (total_write.saturating_sub(last_write)) as f64 / elapsed
    } else {
        0.0
    };

    {
        let mut lt = state.last_update_time.lock();
        *lt = Instant::now();
    }
    {
        let mut lr = state.last_disk_read.lock();
        *lr = total_read;
    }
    {
        let mut lw = state.last_disk_write.lock();
        *lw = total_write;
    }

    let entry = MetricsEntry {
        timestamp: now,
        cpu_usage,
        cpu_per_core: cpu_per_core.clone(),
        memory_total,
        memory_used,
        disk_read_bytes: total_read,
        disk_write_bytes: total_write,
    };

    {
        let mut history = state.history.lock();
        if history.len() >= MAX_HISTORY_SIZE {
            history.pop_front();
        }
        history.push_back(entry);
    }

    MetricsData {
        msg_type: "realtime".to_string(),
        timestamp: now,
        cpu: CpuMetrics {
            usage: cpu_usage,
            per_core: cpu_per_core,
        },
        memory: MemoryMetrics {
            total: memory_total,
            used: memory_used,
            usage_percent: memory_usage,
        },
        disk_io: DiskIoMetrics {
            read_bytes: total_read,
            write_bytes: total_write,
            read_speed,
            write_speed,
        },
    }
}

async fn ws_handler(req: HttpRequest, stream: web::Payload, state: web::Data<AppState>) -> Result<HttpResponse, Error> {
    let resp = accept_async(req).await;
    match resp {
        Ok(ws_stream) => {
            let (write, mut read) = ws_stream.split();
            let state = state.clone();
            let write = Arc::new(Mutex::new(write));

            let write_clone = write.clone();
            tokio::spawn(async move {
                let mut ticker = interval(Duration::from_secs(1));
                loop {
                    ticker.tick().await;
                    let metrics = collect_metrics(&state);
                    let json = serde_json::to_string(&metrics).unwrap();
                    let mut w = write_clone.lock();
                    if w.send(Message::Text(json)).await.is_err() {
                        break;
                    }
                }
            });

            let mut write = write.lock();
            while let Some(msg) = read.next().await {
                if let Ok(Message::Close(_)) = msg {
                    break;
                }
            }
            write.send(Message::Close(None)).await.ok();
            Ok(HttpResponse::Ok().finish())
        }
        Err(e) => {
            log::error!("WebSocket handshake error: {}", e);
            Ok(HttpResponse::BadRequest().body("WebSocket handshake failed"))
        }
    }
}

async fn get_history(query: web::Query<HistoryQuery>, state: web::Data<AppState>) -> HttpResponse {
    let metric = query.metric.clone();
    let duration = query.duration.unwrap_or(3600);

    let now = Utc::now().timestamp();
    let cutoff = now - duration;

    let history = state.history.lock();

    let data: Vec<HistoryEntry> = history
        .iter()
        .filter(|e| e.timestamp >= cutoff)
        .map(|e| {
            let value = match metric.as_str() {
                "cpu" => e.cpu_usage as f64,
                "memory" => if e.memory_total > 0 {
                    (e.memory_used as f64 / e.memory_total as f64) * 100.0
                } else {
                    0.0
                },
                "disk_read" => e.disk_read_bytes as f64,
                "disk_write" => e.disk_write_bytes as f64,
                _ => e.cpu_usage as f64,
            };
            HistoryEntry {
                timestamp: e.timestamp,
                value,
            }
        })
        .collect();

    let response = HistoryResponse {
        metric,
        duration,
        data,
    };

    HttpResponse::Ok().json(response)
}

async fn get_status(state: web::Data<AppState>) -> HttpResponse {
    let history = state.history.lock();
    let uptime = state.start_time.elapsed().as_secs() as i64;
    let server_time = Utc::now().timestamp();

    let response = StatusResponse {
        uptime,
        data_points: history.len(),
        server_time,
    };

    HttpResponse::Ok().json(response)
}

async fn index_handler() -> Result<NamedFile> {
    Ok(NamedFile::open(PathBuf::from("frontend/index.html"))?)
}

#[derive(Deserialize)]
struct HistoryQuery {
    metric: String,
    duration: Option<i64>,
}

#[actix_web::main]
async fn main() -> std::io::Result<()> {
    env_logger::init_from_env(env_logger::Env::default().default_filter_or("info"));

    let state = web::Data::new(AppState {
        history: Arc::new(Mutex::new(VecDeque::with_capacity(MAX_HISTORY_SIZE))),
        last_disk_read: Arc::new(Mutex::new(0)),
        last_disk_write: Arc::new(Mutex::new(0)),
        last_update_time: Arc::new(Mutex::new(Instant::now())),
        start_time: Instant::now(),
    });

    log::info!("Starting sysmon server on http://0.0.0.0:8080");
    log::info!("WebSocket endpoint: ws://0.0.0.0:8080/ws");
    log::info!("API endpoints: /api/history, /api/status");

    HttpServer::new(move || {
        App::new()
            .app_data(state.clone())
            .route("/", web::get().to(index_handler))
            .route("/ws", web::get().to(ws_handler))
            .route("/api/history", web::get().to(get_history))
            .route("/api/status", web::get().to(get_status))
            .service(Files::new("/static", "frontend/static"))
    })
    .bind("0.0.0.0:8080")?
    .run()
    .await
}
