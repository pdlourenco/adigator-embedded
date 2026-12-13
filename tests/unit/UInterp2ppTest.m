classdef UInterp2ppTest < AdigatorTestCase
    % UInterp2ppTest  lib/adigatorGenInterp2pp's input-check identifiers
    % (#271/#272; CI plan TS-U-25).
    %
    % adigatorGenInterp2pp carries a copy of MATLAB's spline data checker
    % (its local chckxy), which raised in MathWorks' MATLAB:chckxy:* namespace.
    % The fork's code raises only adigator:<area>:<id>, so these are now
    % adigator:interp2pp:*. chckxy is a local function and cannot be called
    % directly; this drives it through the public entry point with repeated
    % data sites under the 'spline' method, which reaches its RepeatedSites
    % check. One id pins the family: the ten sites were renamed together.

    methods (Test)
        function repeatedSitesRaiseUnderAdigatorId(tc)
            [X, Y] = meshgrid([1 1 2 3], 1:4);   % x site 1 repeated
            Z = X + Y;
            % MATLAB's own input check runs first; if it rejected the fixture,
            % say so rather than report a wrong-id failure.
            tc.assertEmpty(xyzchk(X, Y, Z), ...
                'xyzchk rejected the fixture before chckxy was reached');
            tc.verifyError(@() adigatorGenInterp2pp(X, Y, Z, 'spline'), ...
                'adigator:interp2pp:RepeatedSites');
        end
    end
end
