classdef UUpdateStructTest < AdigatorTestCase
    % UUpdateStructTest  embedding/adigatorUpdateStruct's type-coercion warning
    % (#271; CI plan TS-U-23).
    %
    % adigatorUpdateStruct casts each incoming value to the class of the
    % default and warns adigatorUpdateStruct:typeCoercion when the cast
    % changed the value. It compared with isequal, which treats NaN as unequal
    % to itself, so a NaN merged into a double field warned although the cast
    % changed nothing. It now compares with isequaln. Both directions are
    % pinned: the no-op cast stays quiet, and the two lossy casts still warn -
    % a fix that silenced the warning outright would pass the first case alone.

    methods (Test)
        function nanIntoDoubleFieldDoesNotWarn(tc)
            s = tc.verifyWarningFree( ...
                @() adigatorUpdateStruct(struct('a', 1), struct('a', NaN)));
            tc.verifyClass(s.a, 'double');
            tc.verifyTrue(isnan(s.a), 'the NaN must be merged unchanged');
        end

        function nanIntoInt32FieldWarns(tc)
            % int32(NaN) is 0: the cast loses the value, so it must warn.
            s = tc.verifyWarning( ...
                @() adigatorUpdateStruct(struct('a', int32(1)), struct('a', NaN)), ...
                'adigatorUpdateStruct:typeCoercion');
            tc.verifyEqual(s.a, int32(0));
        end

        function fractionIntoInt32FieldWarns(tc)
            % int32(1.5) is 2: the cast rounds, so it must warn.
            s = tc.verifyWarning( ...
                @() adigatorUpdateStruct(struct('a', int32(1)), struct('a', 1.5)), ...
                'adigatorUpdateStruct:typeCoercion');
            tc.verifyEqual(s.a, int32(2));
        end
    end
end
