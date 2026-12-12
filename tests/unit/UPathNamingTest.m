classdef UPathNamingTest < matlab.unittest.TestCase
    % UPathNamingTest  The toolbox's path namespace rule (#271; CI plan TS-U-24,
    % verifies REQ-C-12).
    %
    % Every function in a folder that startupadigator puts on the MATLAB path
    % must be named adigator* or cada*. A function from another toolbox is
    % unlikely to carry such a name, so ours neither shadow other toolboxes'
    % functions nor are shadowed by them. The rule was broken by four internal
    % helpers and bit in practice: another toolbox on the path defined its own
    % `updatestruct`, adigatorGenHesFile called that one instead of ours, and
    % Hessian generation failed with the other toolbox's error.
    %
    % The folder list is read from startupadigator.m itself, not repeated here,
    % so a folder added to the startup script is scanned automatically; the
    % pin test startupFoldersParseAsExpected then fails by name until its
    % expected list is updated, so a respelled addpath cannot silently narrow
    % the scan. The methods inside class folders (@cada, @cadastruct) are not
    % scanned - they resolve by dispatch, not by path lookup - but the names of
    % class (@*) and package (+*) folders are, since a class or package name is
    % itself a name on the path.
    %
    % Exceptions: startupadigator (the documented entry point users type) and
    % Contents (the toolbox's help listing). Both are user-facing by name.
    %
    % Reads files only and calls no toolbox function, so it needs no
    % PathFixture; its TestClassSetup just locates the root.

    properties (Constant)
        Prefixes   = {'adigator', 'cada'};
        Exceptions = {'startupadigator', 'Contents'};
    end

    properties (Access = private)
        Root
    end

    methods (TestClassSetup)
        function locateRoot(tc)
            % this file lives in tests/unit, so the root is two levels up.
            tc.Root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
        end
    end

    methods (Test)
        function everyPathFunctionCarriesThePrefix(tc)
            folders = UPathNamingTest.startupFolders(tc.Root);
            % A parse that silently found nothing would make the scan vacuous.
            tc.assertGreaterThanOrEqual(numel(folders), 5, sprintf( ...
                'expected >= 5 addpath folders in startupadigator.m, parsed %d', ...
                numel(folders)));

            offenders = strings(0,1);
            nScanned = 0;
            for d = 1:numel(folders)
                folder = fullfile(tc.Root, folders{d});
                tc.assertTrue(isfolder(folder), sprintf( ...
                    'startupadigator.m adds a folder that does not exist: %s', folders{d}));
                files = dir(folder);
                % @class and +package folders put their own name on the path
                subdirs = files([files.isdir]);
                for k = 1:numel(subdirs)
                    sd = subdirs(k).name;
                    if numel(sd) < 2 || ~any(sd(1) == '@+'); continue; end
                    nScanned = nScanned + 1;
                    if ~any(startsWith(sd(2:end), UPathNamingTest.Prefixes))
                        offenders(end+1,1) = string(fullfile(folders{d}, sd)); %#ok<AGROW>
                    end
                end
                files = files(~[files.isdir]);
                for k = 1:numel(files)
                    [~, name, ext] = fileparts(files(k).name);
                    % the file kinds MATLAB resolves as callable by name
                    if isempty(regexp(ext, '^\.(m|mlx|p|mex\w+)$', 'once')); continue; end
                    nScanned = nScanned + 1;
                    if any(strcmp(name, UPathNamingTest.Exceptions)); continue; end
                    if ~any(startsWith(name, UPathNamingTest.Prefixes))
                        offenders(end+1,1) = string(fullfile(folders{d}, files(k).name)); %#ok<AGROW>
                    end
                end
            end
            tc.assertGreaterThan(nScanned, 0, 'scanned no function files at all');

            tc.verifyEmpty(offenders, sprintf([ ...
                'function(s) on the startupadigator path without an adigator/cada ' ...
                'prefix - such a name can shadow, or be shadowed by, another ' ...
                'toolbox''s function (#271). Rename: %s'], strjoin(offenders, ', ')));
        end

        function startupFoldersParseAsExpected(tc)
            % Pins the parser against the current script, so a change to how
            % startupadigator.m spells its addpath calls fails here by name
            % rather than silently narrowing the scan above.
            folders = UPathNamingTest.startupFolders(tc.Root);
            expected = {'', 'lib', fullfile('lib','cadaUtils'), 'util', 'embedding'};
            tc.verifyEqual(sort(folders), sort(expected));
        end
    end

    methods (Static, Access = private)
        function folders = startupFolders(root)
            % Each addpath line of startupadigator.m has the form
            %   addpath(currpath);
            %   addpath([currpath,filesep,'lib',filesep,'cadaUtils']);
            % The quoted segments, joined with filesep, give the folder
            % relative to the root ('' for the root itself).
            txt = fileread(fullfile(root, 'startupadigator.m'));
            calls = regexp(txt, '^[ \t]*addpath\(([^\n]*)\)[ \t]*;', 'tokens', 'lineanchors');
            folders = cell(1, numel(calls));
            for k = 1:numel(calls)
                parts = regexp(calls{k}{1}, '''([^'']*)''', 'tokens');
                parts = [parts{:}];
                if isempty(parts)
                    folders{k} = '';
                else
                    folders{k} = fullfile(parts{:});
                end
            end
        end
    end
end
