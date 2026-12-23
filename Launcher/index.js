#!/usr/bin/env node
// npm delivery only. The Swift executable owns the complete command and protocol.
import { spawn } from 'node:child_process';
import { accessSync, constants, readFileSync, realpathSync } from 'node:fs';
import { createRequire } from 'node:module';
import { constants as signals, release } from 'node:os';
import { dirname, join } from 'node:path';

const require = createRequire(import.meta.url);
const parent = require('../package.json');
const command = parent.name.split('/')[1];
const platform = `${parent.name}-${process.platform}-${process.arch}`;
const recovery = `Reinstall ${parent.name}@${parent.version} with --include=optional or pin ${parent.name}@0.8.0.`;

function fail(message) {
  console.error(`${command}: ${message} ${recovery}`);
  process.exit(1);
}

if (process.platform !== 'darwin' || Number.parseInt(release(), 10) < 25 ||
    !['arm64', 'x64'].includes(process.arch)) {
  fail('Requires macOS 26 or later on Apple silicon or Intel.');
}

let binary;
try {
  const manifest = require.resolve(`${platform}/package.json`);
  const native = JSON.parse(readFileSync(manifest, 'utf8'));
  if (native.name !== platform || native.version !== parent.version ||
      parent.optionalDependencies[platform] !== parent.version) {
    fail(`Mismatched native package, expected ${platform}@${parent.version}.`);
  }
  binary = join(dirname(manifest), 'bin', command);
  if (realpathSync(binary) !== binary) fail('Unexpected native executable path.');
  accessSync(binary, constants.X_OK);
} catch {
  fail(`Missing or unusable ${platform}@${parent.version}.`);
}

const args = process.argv.slice(2);
if (typeof process.execve === 'function') {
  // Retain the host's PID and stdio, including interactive terminal descriptors.
  try {
    process.execve(binary, [binary, ...args], process.env);
  } catch {
    fail('Could not launch the native executable.');
  }
} else {
  // Node releases before execve. Terminate our child on host shutdown.
  const child = spawn(binary, args, { stdio: 'inherit', shell: false });
  for (const signal of ['SIGHUP', 'SIGINT', 'SIGQUIT', 'SIGTERM']) {
    process.on(signal, () => child.kill(signal));
  }
  process.on('exit', () => {
    if (child.exitCode === null && child.signalCode === null) child.kill('SIGKILL');
  });
  child.on('error', () => fail('Could not launch the native executable.'));
  child.on('exit', (code, signal) => {
    process.exitCode = code ?? (128 + signals.signals[signal]);
  });
}
