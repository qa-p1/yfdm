//! A small embedded JavaScript engine (QuickJS). yt-dlp's YouTube challenge
//! solver runs here, so no external runtime is needed on any platform.

use anyhow::{anyhow, Result};

/// What a script may use, and when garbage is looked for. YouTube's player
/// needs about 200 MB, nearly all of it still in use to the end: looking for
/// garbage along the way finds none and takes half of the time.
#[cfg(feature = "js")]
const MEMORY: usize = 768 << 20;
#[cfg(feature = "js")]
const COLLECT_AT: usize = 384 << 20;

/// QuickJS calls itself for nested code. Threads of the app and of phones have
/// far less room for that than a program's first one, so scripts get their own.
#[cfg(feature = "js")]
const STACK: usize = 16 << 20;

/// Evaluate `script` and return everything it printed with `console.log`.
/// One script at a time: a phone has neither memory nor cores for more.
#[cfg(feature = "js")]
pub fn eval(script: &str) -> Result<String> {
    static ONE: std::sync::Mutex<()> = std::sync::Mutex::new(());
    let _one = ONE.lock().unwrap_or_else(|e| e.into_inner());
    std::thread::scope(|s| {
        std::thread::Builder::new()
            .name("yfdm-js".into())
            .stack_size(STACK)
            .spawn_scoped(s, || run(script))?
            .join()
            .map_err(|_| anyhow!("the script engine stopped"))?
    })
}

#[cfg(feature = "js")]
fn run(script: &str) -> Result<String> {
    use rquickjs::{prelude::Rest, CatchResultExt, Context, Function, Object, Runtime};
    use std::sync::{Arc, Mutex};

    let rt = Runtime::new()?;
    rt.set_memory_limit(MEMORY);
    rt.set_gc_threshold(COLLECT_AT);
    rt.set_max_stack_size(STACK - (2 << 20));
    let ctx = Context::full(&rt)?;
    let out = Arc::new(Mutex::new(String::new()));
    let sink = out.clone();
    ctx.with(|ctx| -> Result<()> {
        let console = Object::new(ctx.clone())?;
        let log = Function::new(ctx.clone(), move |args: Rest<rquickjs::Coerced<String>>| {
            let line: Vec<String> = args.0.into_iter().map(|c| c.0).collect();
            let mut o = sink.lock().unwrap();
            o.push_str(&line.join(" "));
            o.push('\n');
        })?;
        console.set("log", log.clone())?;
        console.set("info", log.clone())?;
        console.set("warn", Function::new(ctx.clone(), |_: Rest<rquickjs::Value>| {})?)?;
        console.set("error", Function::new(ctx.clone(), |_: Rest<rquickjs::Value>| {})?)?;
        console.set("debug", Function::new(ctx.clone(), |_: Rest<rquickjs::Value>| {})?)?;
        ctx.globals().set("console", console)?;
        // As browsers and Node run a script. yt-dlp's solver counts on it: its
        // stand-in for structuredClone doesn't exist in strict code.
        let mut how = rquickjs::context::EvalOptions::default();
        how.strict = false;
        ctx.eval_with_options::<(), _>(script, how)
            .catch(&ctx)
            .map_err(|e| anyhow!("script error: {e}"))?;
        Ok(())
    })?;
    let s = out.lock().unwrap().clone();
    Ok(s)
}

#[cfg(not(feature = "js"))]
pub fn eval(_script: &str) -> Result<String> {
    Err(anyhow!("JavaScript engine not built in"))
}

#[cfg(all(test, feature = "js"))]
mod tests {
    #[test]
    fn prints_json() {
        let out = super::eval("const o = {a: [1, 2]}; console.log(JSON.stringify(o?.a ?? []));").unwrap();
        assert_eq!(out, "[1,2]\n");
    }

    /// The way yt-dlp's solver brings what an engine lacks.
    #[test]
    fn a_function_in_a_block_is_there_for_all() {
        let out = super::eval(
            "const copy = o => structuredClone(o);
             if (typeof structuredClone !== 'function') { function structuredClone(x) { return JSON.parse(JSON.stringify(x)); } }
             console.log(copy({a: 1}).a);",
        )
        .unwrap();
        assert_eq!(out.trim(), "1");
    }

    #[test]
    fn deep_code_ends_in_an_error_and_not_in_a_crash() {
        let deep = format!("console.log({}1{})", "(".repeat(5000), ")".repeat(5000));
        assert_eq!(super::eval(&deep).unwrap().trim(), "1");
        assert!(super::eval("(function f() { f() })()").is_err());
    }

    #[test]
    fn reports_errors() {
        assert!(super::eval("throw new Error('nope')").is_err());
    }

    #[test]
    fn modern_syntax() {
        let out = super::eval(
            "class A { #x = 2; get x() { return this.#x } }; const {x} = new A(); console.log([x].map(v => v * 21).at(-1));",
        )
        .unwrap();
        assert_eq!(out.trim(), "42");
    }
}
