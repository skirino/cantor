"""Keep the real Unison broker's supervisor stdin open until the container is stopped."""

import asyncio
import os
import signal

BROKER_HOST = "0.0.0.0"
BROKER_PORT = 8080


async def wait_until_listening(process):
    for _attempt in range(300):
        if process.returncode is not None:
            raise RuntimeError(f"cantor-broker exited during startup with status {process.returncode}")
        try:
            _reader, writer = await asyncio.open_connection("127.0.0.1", BROKER_PORT)
            writer.close()
            await writer.wait_closed()
            print("broker ready", flush=True)
            return
        except OSError:
            await asyncio.sleep(0.1)
    raise RuntimeError("cantor-broker did not listen within 30 seconds")


async def stop_broker(process):
    if process.returncode is not None:
        return
    if process.stdin is not None:
        process.stdin.close()
    try:
        await asyncio.wait_for(process.wait(), 5)
    except TimeoutError:
        process.terminate()
        try:
            await asyncio.wait_for(process.wait(), 2)
        except TimeoutError:
            process.kill()
            await process.wait()


async def main():
    wait_seconds = os.environ.get("CANTOR_BROKER_WAIT_SECONDS", "3")
    process = await asyncio.create_subprocess_exec(
        "/cantor/cantor-broker", BROKER_HOST, str(BROKER_PORT), wait_seconds,
        stdin=asyncio.subprocess.PIPE,
    )
    loop = asyncio.get_running_loop()
    stopped = asyncio.Event()
    for signum in (signal.SIGTERM, signal.SIGINT):
        loop.add_signal_handler(signum, stopped.set)
    ready = asyncio.create_task(wait_until_listening(process))
    broker_exit = asyncio.create_task(process.wait())
    try:
        await asyncio.wait_for(ready, 35)
        done, _pending = await asyncio.wait(
            (broker_exit, asyncio.create_task(stopped.wait())),
            return_when=asyncio.FIRST_COMPLETED,
        )
        if broker_exit in done:
            raise RuntimeError(f"cantor-broker exited with status {process.returncode}")
    finally:
        ready.cancel()
        await stop_broker(process)
        await asyncio.gather(ready, broker_exit, return_exceptions=True)


if __name__ == "__main__":
    asyncio.run(main())
