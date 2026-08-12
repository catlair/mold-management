use std::fs::{self, File};
use std::io::Write;
use std::path::{Path, PathBuf};
use uuid::Uuid;

pub fn temporary_path(target: &Path, extension: &str) -> Result<PathBuf, String> {
    let parent = target
        .parent()
        .ok_or_else(|| format!("无法确定目标文件目录「{}」", target.display()))?;
    let file_name = target
        .file_name()
        .and_then(|value| value.to_str())
        .unwrap_or("data");
    Ok(parent.join(format!(
        ".{}.{}.{}",
        file_name,
        Uuid::new_v4(),
        extension.trim_start_matches('.')
    )))
}

pub fn atomic_write(target: &Path, data: &[u8]) -> Result<(), String> {
    let parent = target
        .parent()
        .ok_or_else(|| format!("无法确定目标文件目录「{}」", target.display()))?;
    fs::create_dir_all(parent)
        .map_err(|e| format!("创建目录失败「{}」: {}", parent.display(), e))?;

    let temporary = temporary_path(target, "tmp")?;
    let result = (|| {
        let mut file = File::create(&temporary)
            .map_err(|e| format!("创建临时文件失败「{}」: {}", temporary.display(), e))?;
        file.write_all(data)
            .map_err(|e| format!("写入临时文件失败「{}」: {}", temporary.display(), e))?;
        file.sync_all()
            .map_err(|e| format!("刷新临时文件失败「{}」: {}", temporary.display(), e))?;
        drop(file);
        match replace_file(&temporary, target) {
            Ok(()) => Ok(()),
            Err(primary) => {
                // 原子替换被拦截（如安全软件 HIPS 进程级拦截 MoveFileExW 替换已存在文件）时，
                // 降级为直接覆盖写目标文件：牺牲原子性换取可用性（写入内容完整正确，仅断电/崩溃窗口内可能残留半截文件）。
                eprintln!(
                    "原子替换失败「{}」，降级为直接覆盖写: {}",
                    target.display(),
                    primary
                );
                let mut direct = File::create(target).map_err(|e| {
                    format!(
                        "降级覆盖写失败「{}」: {}（原子替换原因: {}）",
                        target.display(),
                        e,
                        primary
                    )
                })?;
                direct.write_all(data).map_err(|e| {
                    format!(
                        "降级覆盖写失败「{}」: {}（原子替换原因: {}）",
                        target.display(),
                        e,
                        primary
                    )
                })?;
                direct.sync_all().map_err(|e| {
                    format!(
                        "降级覆盖写失败「{}」: {}（原子替换原因: {}）",
                        target.display(),
                        e,
                        primary
                    )
                })?;
                drop(direct);
                Ok(())
            }
        }
    })();

    if result.is_err() && temporary.exists() {
        let _ = fs::remove_file(&temporary);
    }
    result
}

pub fn atomic_write_json<T: serde::Serialize + ?Sized>(
    target: &Path,
    value: &T,
) -> Result<(), String> {
    let content = serde_json::to_vec_pretty(value)
        .map_err(|e| format!("序列化 JSON 失败「{}」: {}", target.display(), e))?;
    atomic_write(target, &content)
}

#[cfg(windows)]
pub fn replace_file(source: &Path, target: &Path) -> Result<(), String> {
    use std::os::windows::ffi::OsStrExt;
    use windows_sys::Win32::Storage::FileSystem::{
        MoveFileExW, MOVEFILE_REPLACE_EXISTING, MOVEFILE_WRITE_THROUGH,
    };

    let source_wide: Vec<u16> = source.as_os_str().encode_wide().chain(Some(0)).collect();
    let target_wide: Vec<u16> = target.as_os_str().encode_wide().chain(Some(0)).collect();
    let flags = MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH;
    let mut last_error = std::io::Error::from_raw_os_error(0);
    // 目标可能被外部程序（Excel、杀毒实时扫描等）瞬时占用，短重试后仍失败才报错。
    for attempt in 0..5 {
        let result = unsafe { MoveFileExW(source_wide.as_ptr(), target_wide.as_ptr(), flags) };
        if result != 0 {
            return Ok(());
        }
        last_error = std::io::Error::last_os_error();
        std::thread::sleep(std::time::Duration::from_millis(150 * (attempt + 1)));
    }
    Err(format!(
        "原子替换文件失败「{}」→「{}」（重试 5 次后仍失败）: {}；目标文件可能正被 Excel 或其他程序打开，请关闭后重试",
        source.display(),
        target.display(),
        last_error
    ))
}

#[cfg(not(windows))]
pub fn replace_file(source: &Path, target: &Path) -> Result<(), String> {
    fs::rename(source, target).map_err(|e| {
        format!(
            "原子替换文件失败「{}」→「{}」: {}",
            source.display(),
            target.display(),
            e
        )
    })
}

pub fn sync_file(path: &Path) -> Result<(), String> {
    File::options()
        .read(true)
        .write(true)
        .open(path)
        .and_then(|file| file.sync_all())
        .map_err(|e| format!("刷新文件失败「{}」: {}", path.display(), e))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn atomic_write_replaces_existing_content() {
        let root = std::env::temp_dir().join(format!("mold-storage-test-{}", Uuid::new_v4()));
        fs::create_dir_all(&root).unwrap();
        let target = root.join("config.json");
        fs::write(&target, b"old").unwrap();
        atomic_write(&target, b"new").unwrap();
        assert_eq!(fs::read(&target).unwrap(), b"new");
        assert!(fs::read_dir(&root).unwrap().all(|entry| !entry
            .unwrap()
            .file_name()
            .to_string_lossy()
            .contains(".tmp")));
        fs::remove_dir_all(root).unwrap();
    }
}
