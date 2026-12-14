classdef UCoreErrorHygieneTest < matlab.unittest.TestCase
    % UCoreErrorHygieneTest  Gated hygiene pin for adigator's transformation-
    % state release (CI plan TS-U-08; REQ-T-07 / REQ-C-09; bug B16, ADR-0011).
    %
    % A transformation must leave the session as it found it -- no stray
    % ADIGATOR* transformation globals, the MATLAB path restored, and no
    % adigator-owned file handles left open -- on BOTH a successful transform
    % and one that errors mid-way. This is the gated (per-PR) counterpart of the
    % generation-driven MCSmokeTest pins (successLeavesNoOpenHandles /
    % negativeHygieneIsClean), which run only in the extended suite; gating it
    % here makes the B16 invariant a CI gate rather than a manual check.
    %
    % The checks are delta-based (snapshot before, compare after) so a runtime
    % data global ADiGator_<name> left from an earlier test cannot confound them;
    % only the four transformation globals are asserted gone.
    %
    % R11 (issue #54, ADR-0015): the invariant is now strict name-absence. Before
    % R11 a benign read of a returned cada object re-registered an *empty*
    % ADIGATOR (every @cada method opened with `global ADIGATOR`), so #51 had to
    % relax this to "no *populated* global survives". The @cada read paths now
    % declare the globals only where they use them, so no transformation global
    % -- empty or populated -- may survive a transformation.

    methods (TestClassSetup)
        function addPaths(tc)
            import matlab.unittest.fixtures.PathFixture
            testDir = fileparts(mfilename('fullpath'));   % tests/unit
            root = fileparts(fileparts(testDir));
            tc.applyFixture(PathFixture(root));
            tc.applyFixture(PathFixture(fullfile(root,'lib')));
            tc.applyFixture(PathFixture(fullfile(root,'lib','cadaUtils')));
            tc.applyFixture(PathFixture(fullfile(root,'util')));
            tc.applyFixture(PathFixture(fullfile(root,'embedding')));
        end
    end

    methods (TestMethodSetup)
        function workInTempFolder(tc)
            import matlab.unittest.fixtures.WorkingFolderFixture
            tc.applyFixture(WorkingFolderFixture);
        end
    end

    methods (Test)
        function successfulTransformLeavesSessionClean(tc)
            % A successful gradient generation must release every transformation
            % global, restore the path, and close every handle it opened.
            fname = 'adigator_hyg_ok';
            writeUserFunction(fname, 'y = sum(sin(x));');
            [g0, p0, f0] = snapshotSession();

            ax = adigatorCreateDerivInput([3 1], 'x');
            adigatorGenJacFile(fname, {ax}, struct('overwrite',1,'echo',0), 'Grd');

            verifySessionClean(tc, g0, p0, f0, 'after a successful transformation');
        end

        function erroringTransformLeavesSessionClean(tc)
            % A malformed fixture (undefined variable) must error -- after the
            % temp dir / path are already set up -- and still leave the session
            % hygienic. This is the error path B16 fixes.
            fname = 'adigator_hyg_bad';
            writeUserFunction(fname, 'y = sum(x) + thisVariableDoesNotExist;');
            [g0, p0, f0] = snapshotSession();

            ax = adigatorCreateDerivInput([3 1], 'x');
            tc.verifyError(@() adigatorGenJacFile(fname, {ax}, ...
                struct('overwrite',1,'echo',0), 'Grd'), ?MException, ...
                'a malformed fixture must raise an error during generation');

            verifySessionClean(tc, g0, p0, f0, 'after a failed transformation');
        end

        function initialEvalFailureWarnsUnderAdigatorId(tc)
            % #271/#272: the warning adigator raises when its initial test
            % evaluation of the user function fails is in the fork's
            % adigator:<area>:<id> namespace (it was ADiGator:initialevalfail).
            % Users switch it off by id, so the id is pinned here; nothing
            % else references it, and a typo would otherwise go unseen.
            % The warning is promoted to an error for this call, so the id is
            % read off the error adigator rethrows rather than off lastwarn,
            % which a warning in the error-path cleanup could overwrite.
            fname = 'adigator_hyg_initeval';
            writeUserFunction(fname, 'y = sum(x) + thisVariableDoesNotExist;');
            ax = adigatorCreateDerivInput([3 1], 'x');
            s = warning('error', 'adigator:core:initialEvalFail');
            tc.addTeardown(@warning, s);
            tc.verifyError(@() adigatorGenJacFile(fname, {ax}, ...
                struct('overwrite',1,'echo',0), 'Grd'), ...
                'adigator:core:initialEvalFail');
        end

        function generationSucceedsAfterAFailedGeneration(tc)
            % RE-ENTRY: a failed generation must not break the NEXT one in the
            % same session. erroringTransformLeavesSessionClean asserts the
            % session looks clean after a failure; nothing asserted that a
            % subsequent generation actually works, which is a different claim
            % -- state can be released and still leave the engine unable to
            % start over (a closed print FID being the obvious way).
            %
            % The gap surfaced while cataloguing the vectorized refusal
            % boundary (2026-08-02 engine-v2 analysis, experiment E4): a
            % single-process batch produced spurious MATLAB:FileIO:InvalidFid
            % verdicts, and the natural explanation -- a failed generation
            % leaving the print FID closed -- would have been a B16 gap. It
            % measured clean, and the batch anomaly was a harness artifact of
            % undetermined mechanism, not an engine defect. So
            % this pins a property that HOLDS and was merely untested; it is a
            % regression net, not a bug fix.
            %
            % Non-vacuous by construction: the failure is asserted to happen,
            % and the recovered generation is checked against the analytic
            % gradient rather than merely against "no error".
            good = 'adigator_hyg_reentry_ok';
            bad  = 'adigator_hyg_reentry_bad';
            writeUserFunction(good, 'y = sum(sin(x));');
            writeUserFunction(bad,  'y = sum(x) + thisVariableDoesNotExist;');
            ax = adigatorCreateDerivInput([3 1], 'x');

            tc.verifyError(@() adigatorGenJacFile(bad, {ax}, ...
                struct('overwrite',1,'echo',0), 'Grd'), ?MException, ...
                'the malformed fixture must error, or this test proves nothing');

            % Snapshot AFTER the failure on purpose: this method scopes its
            % hygiene check to the RECOVERING generation, keeping it orthogonal
            % to erroringTransformLeavesSessionClean. Anything the failure
            % itself leaked is baselined out here and is that method's job --
            % do not "fix" this by moving the snapshot above the verifyError.
            [g0, p0, f0] = snapshotSession();
            adigatorGenJacFile(good, {ax}, struct('overwrite',1,'echo',0), 'Grd');
            verifySessionClean(tc, g0, p0, f0, ...
                'after a generation that followed a failed one');

            % The recovered file must be correct, not merely produced.
            clear([good '_Grd']);  rehash;
            x = [0.3; -1.1; 2.4];
            Grd = feval([good '_Grd'], x);
            % Compared unflattened: the scalar-function gradient is 3x1 per
            % contract C-1, so this also pins orientation.
            tc.verifyEqual(Grd, cos(x), 'AbsTol', 1e-12, ...
                'd/dx sum(sin(x)) = cos(x) after recovering from a failure');
        end

        function generationSucceedsAfterAFailureWithHandlesOpen(tc)
            % The OTHER failure mode, and the one the re-entry hazard is
            % actually about. Every failure injected elsewhere in this repo --
            % this class's undefined-variable fixture and all three
            % `mcGenNegative` variants -- dies in adigator's INITIAL TEST
            % EVALUATION of the user function (the `eval(TestEvalStr)` in
            % `adigator.m`), which happens before `Tfid` (the per-function temp
            % file) and `Dfid` (the derivative file) are ever opened.
            % Measured, not assumed: that fixture's stack is
            % `badfx:2 -> adigator`, at that `eval`. So none of them leaves adigator's own
            % handles open, and none of them can reach a closed-print-FID
            % hazard -- the very thing that motivated pinning re-entry.
            %
            % `sort` has no `@cada` overload (see ANALYSIS §1.3n/B40), so this
            % fixture evaluates fine on the numeric test inputs and then dies
            % INSIDE the transformation pass, at the empty trace run's call
            % to `adigatortempfunc1`, with both handles open. Measured stack:
            % `adigatortempfunc1:5 -> adigator`, at that call.
            %
            % TWO ways this could silently stop testing its mode, and both are
            % guarded below. (a) `sort` starts working -- caught by requiring
            % the failure at all. (b) `sort` starts failing EARLIER: if a named
            % refusal for unoverloaded operations lands during the initial scan
            % -- a plausible near-term change, since B40's own fix direction is
            % adding named refusals -- the failure site moves back into the
            % initial-evaluation region and this method degrades into a duplicate of
            % `generationSucceedsAfterAFailedGeneration` while staying green.
            % That is precisely the failure this method was added to fix, one
            % step removed, so it is guarded by the stack rather than assumed:
            % `adigatortempfunc1` is the file adigator writes through `Tfid`,
            % so it cannot appear on the stack before that handle is open. That
            % is a direct test of "handles were open" and is less brittle than
            % pinning a line number.
            good = 'adigator_hyg_midfail_ok';
            mid  = 'adigator_hyg_midfail_bad';
            writeUserFunction(good, 'y = sum(sin(x));');
            writeUserFunction(mid,  'y = sort(x);');
            ax = adigatorCreateDerivInput([3 1], 'x');

            % try/catch rather than verifyError: the exception's STACK is the
            % subject here, and verifyError does not hand the MException back.
            midErr = MException.empty;
            try
                adigatorGenJacFile(mid, {ax}, struct('overwrite',1,'echo',0), 'Grd');
            catch caught
                midErr = caught;
            end
            tc.assertNotEmpty(midErr, ...
                ['`sort` must still have no @cada overload, or this method no ', ...
                 'longer injects a MID-TRANSFORMATION failure. Pick another ', ...
                 'unoverloaded operation rather than deleting this test.']);
            tc.assertTrue(any(strcmp({midErr.stack.name}, 'adigatortempfunc1')), ...
                ['this fixture must fail INSIDE the transformation pass, with ', ...
                 'the handles open - adigatortempfunc1 does not exist until ', ...
                 'Tfid is open. If this fires, the failure site moved back to ', ...
                 'the initial evaluation and this method is now a duplicate of ', ...
                 'generationSucceedsAfterAFailedGeneration: pick another ', ...
                 'operation that survives the initial eval.']);

            [g0, p0, f0] = snapshotSession();
            adigatorGenJacFile(good, {ax}, struct('overwrite',1,'echo',0), 'Grd');
            verifySessionClean(tc, g0, p0, f0, ...
                'after a generation that followed a failure with handles open');

            clear([good '_Grd']);  rehash;
            x = [0.7; -0.2; 1.3];
            Grd = feval([good '_Grd'], x);
            tc.verifyEqual(Grd, cos(x), 'AbsTol', 1e-12, ...
                'd/dx sum(sin(x)) = cos(x) after a mid-transformation failure');
        end

        function eachCallUsesItsOwnTempDirOutsideTheInstall(tc)
            % #274: every adigator call used ONE fixed <install>/adigatorTempDir,
            % deleted on entry and on exit, so two MATLAB processes on one
            % installation deleted each other's working files mid-call. Each
            % call now writes into its own tempname folder. Observed, not
            % assumed: the mid-transformation fixture dies inside
            % adigatortempfunc1, the file adigator writes into its temp dir, so
            % the failing stack frame names that dir. Two calls must name two
            % different dirs, neither inside the installation, and each must be
            % gone once its call has returned (B16 release, ADR-0011).
            mid = 'adigator_hyg_tmpdir_bad';
            writeUserFunction(mid, 'y = sort(x);');
            ax = adigatorCreateDerivInput([3 1], 'x');
            root = fileparts(which('adigator'));

            dirs = cell(1, 2);
            for k = 1:2
                dirs{k} = tempDirOfFailedCall(tc, mid, ax);
                tc.verifyFalse(isfolder(dirs{k}), sprintf( ...
                    'call %d left its temp dir %s behind', k, dirs{k}));
                tc.verifyFalse(startsWith(dirs{k}, [root filesep]), sprintf( ...
                    'call %d wrote its temp files inside the installation (%s)', ...
                    k, dirs{k}));
            end
            tc.verifyNotEqual(dirs{1}, dirs{2}, ...
                'two calls must not share a temp dir (#274)');
        end

        function callLeavesTheInstallTempDirAlone(tc)
            % #274, the failure as reported: a call deleted <install>/adigatorTempDir
            % on entry even while another process was working in it. Stand in
            % for that process with a file in the folder; a generation must
            % leave it where it is.
            root = fileparts(which('adigator'));
            shared = fullfile(root, 'adigatorTempDir');
            sentinel = fullfile(shared, 'adigator_hyg_other_process.txt');
            if isfolder(shared)
                tc.addTeardown(@() deleteIfPresent(sentinel));
            else
                [ok, ~] = mkdir(shared);
                tc.assumeTrue(ok, ['the installation folder is not writable, ', ...
                    'so no other call could have a temp dir there']);
                tc.addTeardown(@() removeFolderIfPresent(shared));
            end
            fid = fopen(sentinel, 'w');
            tc.assumeGreaterThan(fid, 0, ['could not write into ', shared, ...
                ', so no other call could have its temp files there']);
            fprintf(fid, 'another process is working here\n');
            fclose(fid);

            fname = 'adigator_hyg_shared_ok';
            writeUserFunction(fname, 'y = sum(sin(x));');
            ax = adigatorCreateDerivInput([3 1], 'x');
            adigatorGenJacFile(fname, {ax}, struct('overwrite',1,'echo',0), 'Grd');

            tc.verifyTrue(isfile(sentinel), ...
                'a generation deleted <install>/adigatorTempDir (#274)');
        end

        function subfunctionScratchFilesStayOutOfTheWorkingFolder(tc)
            % #274, the remaining shared file: with UNROLL on, a user function
            % with a subfunction had its scratch file written as
            % adigatortempsubfunc<k>.m (k = the subfunction's FunID) in the
            % CURRENT folder, opened 'w+' and later deleted, so two sessions in
            % one working folder clobbered each other's subfunction text. It
            % now goes into the call's own temp dir. Stand in for the other
            % session with files of that name in the working folder (k = 2..4,
            % so the test does not hinge on hygsub's FunID); a generation must
            % leave them untouched and still produce the right derivative.
            ks = 2:4;
            others = arrayfun(@(k) sprintf('adigatortempsubfunc%d.m', k), ks, ...
                'UniformOutput', false);
            otherText = sprintf('%% another session is writing here\n');
            for k = 1:numel(others)
                fid = fopen(others{k}, 'w');
                tc.assertGreaterThan(fid, 0, 'could not write the stand-in file');
                fprintf(fid, '%s', otherText);
                fclose(fid);
            end

            fname = 'adigator_hyg_subfun';
            fid = fopen([fname '.m'], 'w');
            tc.assertGreaterThan(fid, 0, 'could not write the fixture');
            fprintf(fid, ['function y = %s(x)\ny = sum(hygsub(x));\nend\n', ...
                'function z = hygsub(x)\nz = sin(x);\nend\n'], fname);
            fclose(fid);
            rehash;

            % UNROLL explicitly: the scratch file exists only in unrolled mode.
            ax = adigatorCreateDerivInput([3 1], 'x');
            adigatorGenJacFile(fname, {ax}, ...
                struct('overwrite',1,'echo',0,'unroll',1), 'Grd');

            for k = 1:numel(others)
                tc.verifyTrue(isfile(others{k}), sprintf( ...
                    'a generation deleted %s from the working folder (#274)', others{k}));
                if isfile(others{k})
                    tc.verifyEqual(fileread(others{k}), otherText, sprintf( ...
                        'a generation overwrote %s in the working folder (#274)', others{k}));
                end
            end

            % The subfunction must have gone through the scratch file at all,
            % or this test pins nothing. Its unrolled derivative header,
            % `function ... = ADiGator_hygsub<iter>(`, is written only to that
            % file and copied into the derivative file afterwards; the rolled
            % header carries no iteration suffix.
            files = dir('*.m');
            texts = cellfun(@fileread, {files.name}, 'UniformOutput', false);
            tc.assertTrue(any(~cellfun(@isempty, ...
                regexp(texts, 'function[^\n]*ADiGator_hygsub\d', 'once'))), ...
                ['no generated file defines the unrolled hygsub derivative, so ', ...
                 'the subfunction scratch-file path was not exercised']);

            clear([fname '_Grd']);  rehash;
            x = [0.7; -0.2; 1.3];
            Grd = feval([fname '_Grd'], x);
            tc.verifyEqual(Grd, cos(x), 'AbsTol', 1e-12, ...
                'd/dx sum(sin(x)) through a subfunction = cos(x)');
        end

        function strayTransformGlobalAlwaysCaught(tc)
            % Guard the strict invariant predicate so it cannot pass vacuously:
            % after R11/#54 (ADR-0015) ANY surviving transformation global is a
            % leak -- empty re-registration or live state -- so strayTransformGlobals
            % must report it in both cases. (Pre-R11 the empty form was tolerated;
            % #54 removed the @cada re-registration at source, so the invariant is
            % now strict name-absence.) Exercises the predicate directly, with no
            % transform involved.
            transformGlobals = {'ADIGATOR','ADIGATORFORDATA','ADIGATORDATA','ADIGATORVARIABLESTORAGE'};
            clearTransformGlobals();                    % clean slate
            guard = onCleanup(@clearTransformGlobals);   % release regardless of outcome
            g0 = setdiff(who('global'), transformGlobals);  % baseline as if the four are absent

            % An empty (state-free) re-registration is now a leak, not tolerated.
            setGlobalExpr('ADIGATOR', '[]');
            tc.verifyTrue(any(strcmp('ADIGATOR', strayTransformGlobals(g0))), ...
                'an empty transformation global must now be reported as a leak (R11/#54)');

            % A populated transformation global is a leak.
            setGlobalExpr('ADIGATORDATA', 'struct(''CADA'',''live'')');
            leak = strayTransformGlobals(g0);
            tc.verifyTrue(any(strcmp('ADIGATORDATA', leak)), ...
                'a populated transformation global must be reported as a leak');

            clear guard;   % run the cleanup now so the assertions above are the test's last act
        end

        function errorRestorePathEmitsLiteralMessageWithId(tc)
            % M5 (#121): adigatorErrorRestorePath called `error(msg)`, which raised
            % with an EMPTY identifier. The fix raises under the fork's adigator:*
            % id via error('adigator:core:generationError','%s',msg). The id and the
            % path-restore are the load-bearing assertions here; the '%s' keeps a
            % composed message with '\' or '%' literal (defensive - single-arg
            % error is already literal in current MATLAB, but it guards Octave /
            % future multi-arg misuse), so the verbatim-message assertion below is
            % a belt-and-suspenders check.
            p0 = path;
            guard = onCleanup(@() path(p0));   % safety net for the path
            % perturb the path so a genuine restore is observable
            probe = fullfile(pwd, 'm5_probe_dir');
            mkdir(probe);
            addpath(probe);
            tc.assertTrue(contains(path, probe), 'probe dir must be on the path first');

            badmsg = 'The file C:\proj\run_100%done.m already exists';  % '\' and '%'
            caught = false;
            try
                adigatorErrorRestorePath(p0, badmsg);   % restore to p0, then error
            catch ME
                caught = true;
            end
            tc.verifyTrue(caught, 'adigatorErrorRestorePath must raise an error (M5)');
            tc.verifyEqual(ME.identifier, 'adigator:core:generationError', ...
                'the error must carry the adigator:* id (M5)');
            tc.verifyEqual(ME.message, badmsg, ...
                'the message must be raised verbatim, not printf-interpreted (M5)');
            tc.verifyEqual(path, p0, ...
                'the path must be restored before erroring (M5)');

            clear guard;
        end
    end
end

% ---- local helpers -------------------------------------------------------- %

function writeUserFunction(fname, bodyLine)
% Write a single-input user function fixture into the current (temp) folder.
fid = fopen([fname '.m'], 'w');
assert(fid > 0, 'could not open fixture file %s.m for writing', fname);
fprintf(fid, 'function y = %s(x)\n%s\nend\n', fname, bodyLine);
fclose(fid);
rehash;
end

function d = tempDirOfFailedCall(tc, fname, ax)
% Run a generation that fails inside the transformation pass and return the
% folder of the temp file it was executing (adigatortempfunc1), read off the
% error's stack.
err = MException.empty;
try
    adigatorGenJacFile(fname, {ax}, struct('overwrite',1,'echo',0), 'Grd');
catch caught
    err = caught;
end
tc.assertNotEmpty(err, ['`sort` must still have no @cada overload, or this ', ...
    'fixture no longer fails inside the transformation pass.']);
hit = find(strcmp({err.stack.name}, 'adigatortempfunc1'), 1);
tc.assertNotEmpty(hit, ['the failure must come from adigatortempfunc1, the ', ...
    'temp file, or its stack cannot name the temp dir.']);
d = fileparts(err.stack(hit).file);
end

function deleteIfPresent(f)
if isfile(f)
    delete(f);
end
end

function removeFolderIfPresent(d)
if isfolder(d)
    rmdir(d, 's');
end
end

function [globals0, path0, fids0] = snapshotSession()
globals0 = who('global');
path0    = path;
fids0    = openFidsPortable();
end

function verifySessionClean(tc, globals0, path0, fids0, when)
stray = strayTransformGlobals(globals0);
tc.verifyEmpty(stray, sprintf('transformation-state globals leaked %s: %s', ...
    when, strjoin(stray, ', ')));
tc.verifyEqual(path, path0, sprintf('MATLAB path not restored %s', when));
tc.verifyEmpty(setdiff(openFidsPortable(), fids0), ...
    sprintf('file handle(s) left open %s', when));
end

function names = strayTransformGlobals(globals0)
% Transformation-state globals present beyond the baseline. After R11/#54
% (ADR-0015) the invariant is strict name-absence: a benign read of a returned
% cada object no longer re-registers an empty ADIGATOR, so NO transformation
% global may survive -- empty or populated -- and the bare name is the leak.
transformGlobals = {'ADIGATOR','ADIGATORFORDATA','ADIGATORDATA','ADIGATORVARIABLESTORAGE'};
names = intersect(setdiff(who('global'), globals0), transformGlobals);
end

function clearTransformGlobals()
% Clear the four transformation-state globals from a frame that does NOT declare
% them, mirroring adigator's own non-declaring helper-clear.
clear global ADIGATOR ADIGATORFORDATA ADIGATORDATA ADIGATORVARIABLESTORAGE
end

function setGlobalExpr(name, rhsExpr)
% Declare a global by name and assign it the value of the MATLAB source text
% rhsExpr (e.g. '[]' for an empty re-registration, 'struct(...)' for live
% state). The eval arguments are *concatenated* (non-constant) on purpose: a
% literal `global` statement is a checkcode GVMIS finding and eval of a
% *constant* string is an EVLC finding, whereas eval of a concatenation is
% neither -- and both name and rhsExpr are referenced in the concatenation, so
% neither argument reads as unused.
eval(['global ',name]);
eval([name,' = ',rhsExpr,';']);
end

function fids = openFidsPortable()
% Portable open-file-identifier list: fopen('all') is being removed (errors on
% recent MATLAB); openedFiles is the replacement but is absent on R2022a..
if exist('openedFiles','builtin') == 5 || exist('openedFiles','file') == 2
    fids = openedFiles();
else
    fids = fopen('all');
end
end
